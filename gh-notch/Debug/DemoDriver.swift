#if DEBUG
import AppKit

/// DEBUG-only scripted run for `--demo`: after a settle, feeds the real
/// `NotchViewModel` state machine a fixed sequence of events (no fake views),
/// marks each step in the motion log, then quits the app.
///
/// Mapping onto the machine: peek = hover_in/hover_out (the compact island
/// appearing and leaving), tap/escape on the full dropdown = open/close,
/// activity = widen/retract. The pointer steps (`press`, `release`, `pointer_in`,
/// `pointer_out`) drive the island's scale on the open island, as a real pointer would.
///
/// The `np_*` steps play a scripted track through `DemoNowPlayingSource` (never the real
/// adapter): `np_start` widens the island, `np_track` plays the track-change peek,
/// `np_peek_end` ends it, `np_open`/`np_close` open and close the panel over the music,
/// `np_pause` flattens the bars and `np_stop` retracts.
///
/// `--snapshot <dir>` (with `--demo` or `--demo-hold`) writes PNGs of the panel's own views,
/// see `SnapshotRecorder`.
///
/// `--demo-hold <step>` runs the script up to and including that step, then leaves the
/// app open and the transient on screen (for screenshots).
@MainActor
final class DemoDriver {

    static var isRequested: Bool {
        CommandLine.arguments.contains("--demo") || holdStep != nil
    }

    /// The step named after `--demo-hold`, if any.
    static var holdStep: String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--demo-hold"), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }

    private struct Step {
        let name: String
        /// Seconds to wait after the step; `nil` is the demo's standard interval.
        let hold: TimeInterval?
        let run: @MainActor (NotchViewModel) -> Void

        init(name: String, hold: TimeInterval? = nil, event: NotchEvent) {
            self.name = name
            self.hold = hold
            self.run = { $0.handle(event) }
        }

        init(name: String, hold: TimeInterval? = nil, run: @escaping @MainActor (NotchViewModel) -> Void) {
            self.name = name
            self.hold = hold
            self.run = run
        }
    }

    private let viewModel: NotchViewModel
    private let nowPlaying: DemoNowPlayingSource
    private let holdStep: String?
    private let recorder: SnapshotRecorder?
    private let settle: TimeInterval = 1.0
    private let interval: TimeInterval = 1.0
    private let cycles = 2
    private var task: Task<Void, Never>?

    private var script: [Step] {
        let activity = ActivityID(raw: "demo")
        let music = nowPlaying
        // The peek lasts `peekDuration`; the step after it waits that long, then ends it.
        let peekHold = NowPlayingActivityLogic.peekDuration
        var paused = DemoNowPlayingSource.second
        paused.isPlaying = false
        return [
            Step(name: "hover_in", event: .peekPosted(PeekContent(id: "demo"))),
            Step(name: "hover_out", event: .escape),
            Step(name: "open", event: .tap),
            Step(name: "press") { $0.setPressed(true) },
            Step(name: "release") { $0.setPressed(false) },
            Step(name: "pointer_in") { $0.setPointerInside(true) },
            Step(name: "pointer_out") { $0.setPointerInside(false) },
            Step(name: "close", event: .escape),
            Step(name: "widen", event: .activityPosted(activity)),
            Step(name: "retract", event: .activityDismissed(activity)),
            Step(name: "np_start", hold: 1.3) { _ in music.emit(DemoNowPlayingSource.first) },
            Step(name: "np_track", hold: peekHold) { _ in music.emit(DemoNowPlayingSource.second) },
            // End the peek on the demo's clock so the island's return is a measurable window.
            Step(name: "np_peek_end") { $0.handle(.timeout(.peek)) },
            Step(name: "np_open", hold: 1.5, event: .tap),
            Step(name: "np_close", event: .escape),
            Step(name: "np_pause") { _ in music.emit(paused) },
            Step(name: "np_stop") { _ in music.emit(.idle) }
        ]
    }

    init(viewModel: NotchViewModel, nowPlaying: DemoNowPlayingSource, recorder: SnapshotRecorder? = nil) {
        self.recorder = recorder
        self.viewModel = viewModel
        self.nowPlaying = nowPlaying
        self.holdStep = Self.holdStep
    }

    func start() {
        task = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: Self.nanos(settle))
            MotionLog.event("demo_start")
            for _ in 0..<cycles {
                for step in script {
                    guard !Task.isCancelled else { return }
                    let holding = step.name == holdStep
                    // A held transient must stay on screen, so its timer is switched off first.
                    if holding { viewModel.suspendAutoDismiss = true }
                    MotionLog.event(step.name)
                    let began = Date()
                    step.run(viewModel)
                    await snapshot(step.name, since: began)
                    if holding {
                        MotionLog.event("demo_hold")
                        return
                    }
                    let rest = (step.hold ?? interval) - Date().timeIntervalSince(began)
                    try? await Task.sleep(nanoseconds: Self.nanos(max(0, rest)))
                }
            }
            MotionLog.event("demo_end")
            NSApp.terminate(nil)
        }
    }

    /// With `--snapshot`: capture `open` and `widen` mid-spring, then every step settled.
    private func snapshot(_ step: String, since began: Date) async {
        guard let recorder else { return }
        var instants = ["open", "widen"].contains(step) ? SnapshotRecorder.midAnimationInstants : []
        instants.append(SnapshotRecorder.settledInstant)
        // A held step stays on screen, so also catch what a late, fully settled view shows.
        if step == holdStep { instants += SnapshotRecorder.heldInstants }
        for instant in instants {
            let wait = Double(instant) / 1000 - Date().timeIntervalSince(began)
            if wait > 0 { try? await Task.sleep(nanoseconds: Self.nanos(wait)) }
            recorder.capture(step: step, ms: Int(Date().timeIntervalSince(began) * 1000))
        }
    }

    private static func nanos(_ seconds: TimeInterval) -> UInt64 {
        UInt64(seconds * 1_000_000_000)
    }
}
#endif
