import AppKit
@testable import gh_notch
import XCTest

/// A controllable source whose stream the test drives, and whose cancellation it counts.
private final class DrivenSource: NowPlayingControllableSource, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<NowPlayingState>.Continuation?
    private(set) var subscriptions = 0
    private(set) var terminations = 0

    var updates: AsyncStream<NowPlayingState> {
        AsyncStream { continuation in
            lock.lock()
            subscriptions += 1
            self.continuation = continuation
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                self?.lock.lock()
                self?.terminations += 1
                self?.lock.unlock()
            }
        }
    }

    func probe() async -> Bool { true }
    func send(_ command: NowPlayingCommand) async {}
    func seek(to seconds: TimeInterval) async {}

    func emit(_ state: NowPlayingState) {
        lock.lock()
        let target = continuation
        lock.unlock()
        target?.yield(state)
    }
}

@MainActor
private func waitUntil(_ condition: @escaping () -> Bool) async {
    for _ in 0..<300 where !condition() {
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
}

private func solidPNG(red: CGFloat, green: CGFloat, blue: CGFloat) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )
    guard let rep else { return Data() }
    for x in 0..<16 {
        for y in 0..<16 {
            rep.setColor(NSColor(deviceRed: red, green: green, blue: blue, alpha: 1), atX: x, y: y)
        }
    }
    return rep.representation(using: .png, properties: [:]) ?? Data()
}

// MARK: - Store lifecycle

@MainActor
final class NowPlayingStoreLifecycleTests: XCTestCase {

    private let track = NowPlayingState(title: "Sonata", artist: "Ludwig", elapsed: 10, duration: 100,
                                        isPlaying: true, bundleID: "com.spotify.client")

    func testStartSubscribesOnceAndStopTerminatesTheSource() async {
        let source = DrivenSource()
        let store = NowPlayingStore(sources: [.adapter: source], osVersion: (27, 2))
        XCTAssertEqual(source.subscriptions, 0, "nothing runs before start()")
        await store.start()
        await waitUntil { source.subscriptions == 1 }
        XCTAssertEqual(source.subscriptions, 1)
        XCTAssertEqual(store.activeBackend, .adapter)

        store.stop()
        await waitUntil { source.terminations == 1 }
        XCTAssertEqual(source.terminations, 1, "stopping must end the source's stream (its process)")
        XCTAssertNil(store.activeBackend)
    }

    func testStopClearsTheStateSoTheIslandCanRetract() async {
        let source = DrivenSource()
        let store = NowPlayingStore(sources: [.adapter: source], osVersion: (27, 2))
        await store.start()
        await waitUntil { source.subscriptions == 1 }
        source.emit(track)
        await waitUntil { store.state.title == "Sonata" }
        XCTAssertTrue(store.state.hasTrack)
        store.stop()
        XCTAssertEqual(store.state, .idle)
        XCTAssertNil(store.artwork)
        XCTAssertNil(store.accent)
    }

    func testStopThenStartResubscribesAndUpdatesFlowAgain() async {
        let source = DrivenSource()
        let store = NowPlayingStore(sources: [.adapter: source], osVersion: (27, 2))
        await store.start()
        await waitUntil { source.subscriptions == 1 }
        store.stop()
        await store.start()
        await waitUntil { source.subscriptions == 2 }
        source.emit(track)
        await waitUntil { store.state.title == "Sonata" }
        XCTAssertEqual(store.state.title, "Sonata")
        store.stop()
    }

    func testStopWithoutStartIsHarmless() {
        let store = NowPlayingStore(sources: [:])
        store.stop()
        XCTAssertEqual(store.state, .idle)
    }

    func testUpdatesAfterStopAreIgnored() async {
        let source = DrivenSource()
        let store = NowPlayingStore(sources: [.adapter: source], osVersion: (27, 2))
        await store.start()
        await waitUntil { source.subscriptions == 1 }
        store.stop()
        source.emit(track)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(store.state, .idle)
    }

    func testAccentIsDerivedOncePerArtworkAndLiftedForContrast() async {
        let source = DrivenSource()
        let store = NowPlayingStore(sources: [.adapter: source], osVersion: (27, 2))
        await store.start()
        await waitUntil { source.subscriptions == 1 }
        var withArt = track
        withArt.artworkData = solidPNG(red: 0.05, green: 0.05, blue: 0.25)
        source.emit(withArt)
        await waitUntil { store.accent != nil }
        let accent = store.accent
        XCTAssertNotNil(accent)
        XCTAssertGreaterThanOrEqual(accent?.contrastOnBlack ?? 0, ArtworkColor.minimumContrast)
        // A position update with the same artwork keeps the accent.
        withArt.elapsed = 50
        source.emit(withArt)
        await waitUntil { store.state.elapsed == 50 }
        XCTAssertEqual(store.accent, accent)
        store.stop()
    }
}

// MARK: - Coordinator: store state to island

@MainActor
final class NowPlayingCoordinatorTests: XCTestCase {

    private func makeViewModel() -> NotchViewModel {
        NotchViewModel(durations: TransientDurations(peek: 0.2, hud: 0.2, activity: 0.2))
    }

    private struct Rig {
        let source: DrivenSource
        let store: NowPlayingStore
        let viewModel: NotchViewModel
        let coordinator: NowPlayingActivityCoordinator
    }

    private func rig() async -> Rig {
        let source = DrivenSource()
        let store = NowPlayingStore(sources: [.adapter: source], osVersion: (27, 2))
        let viewModel = makeViewModel()
        let coordinator = NowPlayingActivityCoordinator(store: store) { [viewModel] }
        coordinator.start()
        await store.start()
        await waitUntil { source.subscriptions == 1 }
        return Rig(source: source, store: store, viewModel: viewModel, coordinator: coordinator)
    }

    private func playing(_ title: String, isPlaying: Bool = true) -> NowPlayingState {
        NowPlayingState(title: title, artist: "A", duration: 200, isPlaying: isPlaying)
    }

    func testPlayWidensPauseKeepsItStopRetracts() async {
        let up = await rig()
        let (source, store, viewModel, coordinator) = (up.source, up.store, up.viewModel, up.coordinator)
        source.emit(playing("One"))
        await waitUntil { viewModel.state == .activity(.nowPlaying) }
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))

        source.emit(playing("One", isPlaying: false))
        await waitUntil { !store.state.isPlaying }
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying), "paused: the island stays, bars lie flat")

        source.emit(.idle)
        await waitUntil { viewModel.state == .collapsed }
        XCTAssertEqual(viewModel.state, .collapsed)
        XCTAssertNil(viewModel.restingActivity)
        coordinator.stop()
        store.stop()
    }

    func testTrackChangePeeks() async {
        let up = await rig()
        let (source, store, viewModel, coordinator) = (up.source, up.store, up.viewModel, up.coordinator)
        source.emit(playing("One"))
        await waitUntil { viewModel.state == .activity(.nowPlaying) }
        source.emit(playing("Two"))
        await waitUntil { if case .peek = viewModel.state { return true } else { return false } }
        guard case .peek(let content) = viewModel.state else { return XCTFail("expected a peek") }
        XCTAssertTrue(content.isNowPlaying)
        XCTAssertEqual(content.duration, 3.0)
        coordinator.stop()
        store.stop()
    }

    func testTheFirstTrackAfterSilenceDoesNotPeek() async {
        let up = await rig()
        let (source, store, viewModel, coordinator) = (up.source, up.store, up.viewModel, up.coordinator)
        source.emit(playing("One"))
        await waitUntil { viewModel.state != .collapsed }
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
        coordinator.stop()
        store.stop()
    }

    func testStoppingMidPeekEndsThePeek() async {
        let up = await rig()
        let (source, store, viewModel, coordinator) = (up.source, up.store, up.viewModel, up.coordinator)
        source.emit(playing("One"))
        await waitUntil { viewModel.state == .activity(.nowPlaying) }
        source.emit(playing("Two"))
        await waitUntil { if case .peek = viewModel.state { return true } else { return false } }
        source.emit(.idle)
        await waitUntil { viewModel.state == .collapsed }
        XCTAssertEqual(viewModel.state, .collapsed)
        coordinator.stop()
        store.stop()
    }

    func testResyncPutsARebuiltPanelBackOnTheMusic() async {
        let up = await rig()
        let (source, store, coordinator) = (up.source, up.store, up.coordinator)
        source.emit(playing("One"))
        await waitUntil { store.state.hasTrack }
        let fresh = makeViewModel()
        let late = NowPlayingActivityCoordinator(store: store) { [fresh] }
        late.start() // starts from idle, so it replays the current track as an activation
        XCTAssertEqual(fresh.state, .activity(.nowPlaying))
        coordinator.stop()
        late.stop()
        store.stop()
    }

    func testExpandedIsNotInterruptedByATrackChange() async {
        let up = await rig()
        let (source, store, viewModel, coordinator) = (up.source, up.store, up.viewModel, up.coordinator)
        source.emit(playing("One"))
        await waitUntil { viewModel.state == .activity(.nowPlaying) }
        viewModel.handle(.tap)
        source.emit(playing("Two"))
        await waitUntil { store.state.title == "Two" }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(viewModel.isExpanded)
        viewModel.handle(.escape)
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
        coordinator.stop()
        store.stop()
    }
}

// MARK: - Settings and process safety

@MainActor
final class NowPlayingSettingsTests: XCTestCase {

    private func makeStore() -> (AppSettingsStore, UserDefaults) {
        let suite = "test.nowplaying.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return (AppSettingsStore(defaults: defaults), defaults)
    }

    func testNowPlayingIsOnAndSpotifyScriptingOffByDefault() {
        let (store, _) = makeStore()
        XCTAssertTrue(store.isNowPlayingEnabled)
        XCTAssertFalse(store.useSpotifyScripting)
    }

    func testTheFeatureToggleIsTheSectionToggle() {
        let (store, defaults) = makeStore()
        store.setSection(.nowPlaying, enabled: false)
        XCTAssertFalse(store.isNowPlayingEnabled)
        XCTAssertFalse(store.visibleSections.contains(.nowPlaying))
        XCTAssertFalse(AppSettingsStore(defaults: defaults).isNowPlayingEnabled)
    }

    func testSpotifyScriptingPersistsUnderTheKeyTheSourceReads() {
        let (store, defaults) = makeStore()
        store.useSpotifyScripting = true
        XCTAssertTrue(defaults.bool(forKey: AppSettingsStore.spotifyScriptingKey))
        XCTAssertTrue(AppSettingsStore(defaults: defaults).useSpotifyScripting)
    }
}

final class AdapterProcessRegistryTests: XCTestCase {

    func testTerminateAllEndsALiveProcessAndForgetsIt() throws {
        let registry = AdapterProcessRegistry()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        registry.add(process)
        try process.run()
        XCTAssertEqual(registry.count, 1)
        XCTAssertTrue(process.isRunning)

        registry.terminateAll()
        process.waitUntilExit()
        XCTAssertFalse(process.isRunning)
        XCTAssertEqual(registry.count, 0)
    }

    func testRemoveForgetsAProcessThatExitedOnItsOwn() {
        let registry = AdapterProcessRegistry()
        let process = Process()
        registry.add(process)
        registry.remove(process)
        XCTAssertEqual(registry.count, 0)
        registry.terminateAll() // nothing to do, must not crash
    }
}
