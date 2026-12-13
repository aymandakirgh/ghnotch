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
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory: lives in the notch, not the Dock. Mirrors LSUIElement so
        // behavior is correct even if the plist is overridden at runtime.
        NSApp.setActivationPolicy(.accessory)

        #if DEBUG
        // The demo plays a scripted track; it never starts the real adapter.
        let demoMusic = DemoDriver.isRequested ? DemoNowPlayingSource() : nil
        let manager = PanelManager(nowPlayingSources: demoMusic.map { [.adapter: $0] })
        #else
        let manager = PanelManager()
        #endif
        manager.start()
        panelManager = manager

        observeScreenChanges()
        quitCleanlyOnTermination()

        #if DEBUG
        if let demoMusic, let viewModel = manager.debugViewModels.first {
            let recorder = SnapshotRecorder.requestedDirectory.map { directory in
                SnapshotRecorder(
                    directory: directory,
                    panel: { [weak manager] in manager?.debugPanel },
                    fallback: { [weak manager] in manager?.debugRootView() }
                )
            }
            let driver = DemoDriver(viewModel: viewModel, nowPlaying: demoMusic, recorder: recorder)
            driver.start()
            demoDriver = driver
        }
        #endif
    }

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
