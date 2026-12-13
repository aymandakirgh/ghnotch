import AppKit
import Observation
import SwiftUI

/// Owns one notch panel (+ view model + gesture monitor) per selected screen,
/// tearing everything down and rebuilding on display changes — the
/// ghost-window-proof approach (docs/PARITY-ROADMAP.md §2.5).
///
/// System-wide feature models (battery, clock, calendar, shelf, now playing) live HERE,
/// not per panel: the shelf's disk index must have a single writer, and duplicated
/// monitors would mean duplicated timers (or adapter processes) per display.
@MainActor
final class PanelManager {

    let battery = BatteryMonitor()
    let clock = ClockModel()
    let calendar = CalendarModel()
    let shelf = ShelfStore()
    /// Created once; started and stopped by the Now Playing toggle and on quit.
    let nowPlaying: NowPlayingStore

    private let settings: AppSettingsStore
    private let nowPlayingForced: Bool
    private var nowPlayingCoordinator: NowPlayingActivityCoordinator?
    private var nowPlayingTask: Task<Void, Never>?
    private var nowPlayingRunning = false
    private var nowPlayingSpotify = false
    private var panels: [NotchPanel] = []
    private var viewModels: [NotchViewModel] = []
    private var commandBars: [CommandBarViewModel] = []
    private let makeCommandBar: @MainActor () -> CommandBarViewModel
    private var monitors: [GestureMonitor] = []
    private var rebuildTask: Task<Void, Never>?

    /// `nowPlayingSources` replaces the real backends (the DEBUG demo passes a scripted
    /// fake) and also keeps the feature on regardless of the setting.
    init(
        settings: AppSettingsStore = .shared,
        nowPlayingSources: [NowPlayingBackend: any NowPlayingControllableSource]? = nil,
        makeCommandBar: @escaping @MainActor () -> CommandBarViewModel = { CommandBarViewModel() }
    ) {
        self.makeCommandBar = makeCommandBar
        self.settings = settings
        self.nowPlayingForced = nowPlayingSources != nil
        self.nowPlaying = NowPlayingStore(sources: nowPlayingSources ?? Self.realNowPlayingSources())
    }

    func start() {
        battery.start()
        clock.start()
        calendar.start()
        let coordinator = NowPlayingActivityCoordinator(store: nowPlaying) { [weak self] in
            self?.viewModels ?? []
        }
        nowPlayingCoordinator = coordinator
        coordinator.start()
        rebuild()
        observeSettings()
        applyNowPlayingSetting()
        observeNowPlayingSettings()
    }

    /// The adapter (when the build bundled it) first, Spotify scripting as the fallback.
    /// The fallback's `probe()` reports the setting and touches nothing until it is on.
    private static func realNowPlayingSources() -> [NowPlayingBackend: any NowPlayingControllableSource] {
        var sources: [NowPlayingBackend: any NowPlayingControllableSource] = [:]
        if let paths = AdapterPaths.bundled() {
            sources[.adapter] = AdapterNowPlayingSource(transport: ProcessAdapterTransport(paths: paths))
        }
        sources[.appleScript] = SpotifyScriptNowPlayingSource(
            runner: NSAppleScriptRunner(),
            artwork: URLSessionArtworkFetcher(),
            isEnabled: { UserDefaults.standard.bool(forKey: AppSettingsStore.spotifyScriptingKey) }
        )
        return sources
    }

    /// Start the store when the feature is on, stop it when it is off. Turning the Spotify
    /// fallback on or off restarts a running store so the chain is probed again.
    private func applyNowPlayingSetting() {
        let enabled = nowPlayingForced || settings.isNowPlayingEnabled
        let spotify = settings.useSpotifyScripting
        defer { nowPlayingSpotify = spotify }
        if enabled {
            guard !nowPlayingRunning || spotify != nowPlayingSpotify else { return }
            nowPlayingRunning = true
            nowPlayingTask?.cancel()
            nowPlayingTask = Task { [nowPlaying] in await nowPlaying.start() }
        } else if nowPlayingRunning {
            stopNowPlaying()
        }
    }

    private func stopNowPlaying() {
        nowPlayingRunning = false
        nowPlayingTask?.cancel()
        nowPlayingTask = nil
        nowPlaying.stop()
    }

    private func observeNowPlayingSettings() {
        withObservationTracking {
            _ = settings.disabledSections
            _ = settings.useSpotifyScripting
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.applyNowPlayingSetting()
                self.observeNowPlayingSettings()
            }
        }
    }

    /// Debounced rebuild — `didChangeScreenParametersNotification` fires in
    /// bursts during display reconfiguration.
    func scheduleRebuild() {
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.rebuild()
        }
    }

    func rebuild() {
        teardownPanels()

        let screens = NSScreen.screens
        guard !screens.isEmpty else { return }
        let descriptors = screens.map(ScreenDescriptor.init(screen:))

        for index in DisplaySelection.targetIndices(of: descriptors, mode: settings.showOnDisplays) {
            let screen = screens[index]
            let viewModel = NotchViewModel()
            let commandBar = makeCommandBar()
            viewModel.notchWidthOverride = settings.notchWidthOverride.map { CGFloat($0) }

            let panel = NotchPanel(viewModel: viewModel)
            panel.attachContent(NotchView(
                viewModel: viewModel,
                battery: battery,
                clock: clock,
                calendar: calendar,
                shelf: shelf,
                nowPlaying: nowPlaying,
                commandBar: commandBar
            ))
            viewModel.update(geometry: .sample(screen), screenFrame: screen.frame)
            panel.orderFrontRegardless()

            let monitor = GestureMonitor(viewModel: viewModel, panel: panel)
            monitor.start()

            panels.append(panel)
            viewModels.append(viewModel)
            commandBars.append(commandBar)
            monitors.append(monitor)
        }
        // New panels start collapsed; put them back on the music that is already playing.
        nowPlayingCoordinator?.resync()
    }

    #if DEBUG
    /// The live view models, for the DEBUG `--demo` driver.
    var debugViewModels: [NotchViewModel] { viewModels }
    /// The first panel's command bar, for the DEBUG `--demo-ai` and `--ai-query` runs.
    var debugCommandBar: CommandBarViewModel? { commandBars.first }
    /// The first panel, for the DEBUG `--snapshot` recorder.
    var debugPanel: NSWindow? { panels.first }
    /// A second SwiftUI root over the same models, for the recorder's `ImageRenderer` fallback.
    func debugRootView() -> AnyView? {
        guard let viewModel = viewModels.first, let commandBar = commandBars.first else { return nil }
        return AnyView(NotchView(
            viewModel: viewModel, battery: battery, clock: clock,
            calendar: calendar, shelf: shelf, nowPlaying: nowPlaying, commandBar: commandBar
        ))
    }
    #endif

    func stop() {
        rebuildTask?.cancel()
        teardownPanels()
        battery.stop()
        clock.stop()
        calendar.stop()
        nowPlayingCoordinator?.stop()
        nowPlayingCoordinator = nil
        stopNowPlaying()
        // Cancelling ends the adapter asynchronously; quitting must not wait for that.
        AdapterProcessRegistry.shared.terminateAll()
    }

    private func teardownPanels() {
        monitors.forEach { $0.stop() }
        panels.forEach { $0.close() } // isReleasedWhenClosed=false: ARC owns them
        monitors.removeAll()
        panels.removeAll()
        viewModels.removeAll()
        commandBars.removeAll()
    }

    /// Re-arm-on-fire observation of the display-affecting settings, so the
    /// Settings window needs no direct handle on the manager.
    private func observeSettings() {
        withObservationTracking {
            _ = settings.showOnDisplays
            _ = settings.notchWidthOverride
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let override = self.settings.notchWidthOverride.map { CGFloat($0) }
                for viewModel in self.viewModels {
                    viewModel.notchWidthOverride = override
                }
                self.scheduleRebuild()
                self.observeSettings()
            }
        }
    }
}

extension ScreenDescriptor {
    @MainActor
    init(screen: NSScreen) {
        let screenNumberKey = NSDeviceDescriptionKey("NSScreenNumber")
        let displayID = (screen.deviceDescription[screenNumberKey] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
        self.init(
            isBuiltIn: displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false,
            hasNotch: screen.safeAreaInsets.top > 0,
            isMenuBarPrimary: screen.frame.origin == .zero
        )
    }
}
