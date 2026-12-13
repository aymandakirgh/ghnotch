import Foundation

/// Pure clocks for the AI surfaces: the thinking sweep and the island orb. The views read
/// these every frame from a `TimelineView`, so tests can pin the maths.
enum SweepLogic {
    /// 0...1 position in a loop of `period` seconds at `time`.
    static func phase(at time: TimeInterval, period: TimeInterval) -> Double {
        guard period > 0, time.isFinite else { return 0 }
        let wrapped = time.truncatingRemainder(dividingBy: period)
        return (wrapped < 0 ? wrapped + period : wrapped) / period
    }
}

enum OrbMode: Equatable {
    /// Waiting for the first token: breathes.
    case thinking
    /// Tokens arriving: swells per chunk and relaxes.
    case streaming
    /// Not animated (Reduce Motion, or the peek's glyph).
    case rest
}

struct OrbFrame: Equatable {
    /// Scale of the orb, around 1.
    var scale: Double
    /// 0...1 glow strength, mapped onto the palette's glow range by the view.
    var glow: Double
}

enum OrbLogic {

    /// - Parameters:
    ///   - time: a monotonically increasing clock (seconds).
    ///   - sincePulse: seconds since the latest chunk arrived.
    static func frame(mode: OrbMode, time: TimeInterval, sincePulse: TimeInterval) -> OrbFrame {
        switch mode {
        case .thinking:
            let breath = sin(2 * Double.pi * SweepLogic.phase(at: time, period: MotionTuning.orbBreathPeriod))
            return OrbFrame(scale: 1 + MotionTuning.orbBreathDepth * breath, glow: (breath + 1) / 2)
        case .streaming:
            let decay = MotionTuning.orbPulseDecay
            let pulse = sincePulse >= 0 && decay > 0 ? exp(-sincePulse / decay) : 0
            return OrbFrame(scale: 1 + MotionTuning.orbPulseGain * pulse, glow: pulse)
        case .rest:
            return OrbFrame(scale: 1, glow: 0.5)
        }
    }
}
