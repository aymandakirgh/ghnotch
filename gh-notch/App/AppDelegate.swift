import AppKit
import SwiftUI

/// AppKit lifecycle owner.
///
/// Responsibilities:
/// - Activate the app as an accessory (no Dock icon, no main menu focus steal).
/// - Boot the `PanelManager` (one panel per selected screen; shared feature
///   models; gesture monitors).
/// - Trigger a (debounced) rebuild when displays change.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var panelManager: PanelManager?
    private var screenObserver: NSObjectProtocol?
    private var terminationSignals: [DispatchSourceSignal] = []
    #if DEBUG
    private var demoDriver: DemoDriver?
    private var demoReel: DemoReel?
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory: lives in the notch, not the Dock. Mirrors LSUIElement so
        // behavior is correct even if the plist is overridden at runtime.
        NSApp.setActivationPolicy(.accessory)

        #if DEBUG
        // The demo plays a scripted track; it never starts the real adapter.
        let demoMusic = (DemoDriver.isRequested || DemoAI.queryText != nil) ? DemoNowPlayingSource() : nil
        let manager = PanelManager(
            nowPlayingSources: demoMusic.map { [.adapter: $0] },
            makeCommandBar: Self.debugCommandBarFactory()
        )
        #else
        let manager = PanelManager()
        #endif
        manager.start()
        panelManager = manager

        observeScreenChanges()
        quitCleanlyOnTermination()

        #if DEBUG
        if let query = DemoAI.queryText, let bar = manager.debugCommandBar,
           let viewModel = manager.debugViewModels.first {
            DemoAI.runQuery(query, bar: bar, viewModel: viewModel)
        }
        if DemoDriver.isRequested, let demoMusic, let viewModel = manager.debugViewModels.first {
            let recorder = SnapshotRecorder.requestedDirectory.map { directory in
                SnapshotRecorder(
                    directory: directory,
                    panel: { [weak manager] in manager?.debugPanel },
                    fallback: { [weak manager] in manager?.debugRootView() },
                    metadata: { [weak viewModel] in
                        guard let viewModel else { return [:] }
                        let kind = String(describing: viewModel.state).split(separator: "(").first.map(String.init)
                        return [
                            "state": kind ?? "unknown",
                            "hasNotch": viewModel.geometry?.hasNotch ?? false,
                            "notchWidth": Double(viewModel.collapsedNotchWidth),
                            "notchHeight": Double(viewModel.collapsedNotchHeight),
                            "panelWidth": Double(
                                viewModel.layout?.panelFrame(override: viewModel.notchWidthOverride).width ?? 0
                            )
                        ]
                    }
                )
            }
            if startReel(manager: manager, viewModel: viewModel, music: demoMusic) { return }
            let driver = DemoDriver(
                viewModel: viewModel, nowPlaying: demoMusic, commandBar: manager.debugCommandBar, recorder: recorder
            )
            driver.start()
            demoDriver = driver
        }
        #endif
    }

    #if DEBUG
    /// `--demo-reel` replaces the step script; returns whether it started.
    private func startReel(manager: PanelManager, viewModel: NotchViewModel, music: DemoNowPlayingSource) -> Bool {
        guard DemoReel.isRequested else { return false }
        let reel = DemoReel(viewModel: viewModel, nowPlaying: music, commandBar: manager.debugCommandBar,
                            panel: { [weak manager] in manager?.debugPanel })
        reel.start()
        demoReel = reel
        return true
    }

    /// The command bar each panel gets: scripted for `--demo-ai`, over the real dispatcher (no
    /// Keychain) for `--ai-query`, the normal one otherwise.
    private static func debugCommandBarFactory() -> @MainActor () -> CommandBarViewModel {
        if DemoAI.isDemoRun { return { DemoAI.makeDemoBar(hold: DemoDriver.holdStep) } }
        if DemoAI.queryText != nil { return { DemoAI.makeQueryBar() } }
        return { CommandBarViewModel() }
    }
    #endif

    func applicationWillTerminate(_ notification: Notification) {
        #if DEBUG
        MotionLog.flush()
        #endif
        panelManager?.stop()
        panelManager = nil
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        screenObserver = nil
    }

    /// A plain SIGTERM or SIGINT would end the process without `applicationWillTerminate`,
    /// leaving the now-playing adapter behind. Route both through a normal quit.
    private func quitCleanlyOnTermination() {
        for signalNumber in [SIGTERM, SIGINT] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            terminationSignals.append(source)
        }
    }

    /// Rebuild panels when displays are connected/disconnected or resolution
    /// changes (e.g. plugging in an external monitor, menu bar resizing).
    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // queue: .main guarantees the main thread; make that visible to
            // the compiler so the MainActor-isolated manager is reachable.
            MainActor.assumeIsolated {
                self?.panelManager?.scheduleRebuild()
            }
        }
    }
}
