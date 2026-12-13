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
@MainActor
final class DemoDriver {

    static var isRequested: Bool { CommandLine.arguments.contains("--demo") }

    private struct Step {
        let name: String
        let run: @MainActor (NotchViewModel) -> Void

        init(name: String, event: NotchEvent) {
            self.name = name
            self.run = { $0.handle(event) }
        }

        init(name: String, run: @escaping @MainActor (NotchViewModel) -> Void) {
            self.name = name
            self.run = run
        }
    }

    private let viewModel: NotchViewModel
    private let settle: TimeInterval = 1.0
    private let interval: TimeInterval = 1.0
    private let cycles = 2
    private var task: Task<Void, Never>?

    private var script: [Step] {
        let activity = ActivityID(raw: "demo")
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
            Step(name: "retract", event: .activityDismissed(activity))
        ]
    }

    init(viewModel: NotchViewModel) {
        self.viewModel = viewModel
    }

    func start() {
        task = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: Self.nanos(settle))
            MotionLog.event("demo_start")
            for _ in 0..<cycles {
                for step in script {
                    guard !Task.isCancelled else { return }
                    MotionLog.event(step.name)
                    step.run(viewModel)
                    try? await Task.sleep(nanoseconds: Self.nanos(interval))
                }
            }
            MotionLog.event("demo_end")
            NSApp.terminate(nil)
        }
    }

    private static func nanos(_ seconds: TimeInterval) -> UInt64 {
        UInt64(seconds * 1_000_000_000)
    }
}
#endif
