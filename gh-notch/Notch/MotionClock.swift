import SwiftUI

/// The one clock behind every time-driven effect, so a DEBUG run can slow the whole island by a
/// factor (`--time-scale 0.25` plays at quarter speed). The demo reel renders itself frame by
/// frame, far slower than 60 fps, and slowing the app lets it capture the same motion densely.
///
/// Release builds have no flag: `scale` is 1 and every function here returns its input untouched.
enum MotionClock {

    #if DEBUG
    /// `--time-scale <factor>` (0 < factor <= 1, default 1). Anything else is ignored.
    static let scale: Double = parseScale(CommandLine.arguments)

    static func parseScale(_ arguments: [String]) -> Double {
        guard let index = arguments.firstIndex(of: "--time-scale"), index + 1 < arguments.count,
              let value = Double(arguments[index + 1]), value > 0, value <= 1 else { return 1 }
        return value
    }

    /// Virtual time is real time stretched about these anchors, so it is continuous and monotonic.
    private static let anchorDate = Date()
    private static let anchorUptime = ProcessInfo.processInfo.systemUptime
    #else
    static let scale: Double = 1
    #endif

    /// A real date, mapped onto the virtual timeline (a `TimelineView` hands out real dates).
    static func date(_ real: Date) -> Date {
        #if DEBUG
        return anchorDate.addingTimeInterval(real.timeIntervalSince(anchorDate) * scale)
        #else
        return real
        #endif
    }

    /// `Date()` on the virtual timeline.
    static func now() -> Date { date(Date()) }

    /// `ProcessInfo.systemUptime` on the virtual timeline.
    static func uptime() -> TimeInterval {
        #if DEBUG
        return anchorUptime + (ProcessInfo.processInfo.systemUptime - anchorUptime) * scale
        #else
        return ProcessInfo.processInfo.systemUptime
        #endif
    }

    /// Real seconds that last `seconds` of virtual time.
    static func wall(_ seconds: TimeInterval) -> TimeInterval { seconds / scale }

    /// Sleep for `seconds` of virtual time.
    static func sleep(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(wall(seconds) * 1_000_000_000))
    }

    /// An animation slowed by the scale.
    static func paced(_ animation: Animation) -> Animation {
        #if DEBUG
        return scale == 1 ? animation : animation.speed(scale)
        #else
        return animation
        #endif
    }
}
