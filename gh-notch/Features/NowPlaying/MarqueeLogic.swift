import Foundation

/// Pure ticker math for titles that overflow their slot: hold at the start, scroll left
/// through the text plus a gap at a fixed speed, wrap, hold again. Nothing scrolls when
/// the text fits. Time is an input, so every frame is a function and trivially testable.
enum MarqueeLogic {

    /// Points per second.
    static let speed: Double = 30
    /// Seconds the text rests at the start of each loop.
    static let hold: TimeInterval = 1.5
    /// Blank run between the end of the text and the start of its repeat.
    static let gap: Double = 28
    /// Width of the soft edge on each side of the window.
    static let fadeWidth: Double = 10

    static func overflows(textWidth: Double, containerWidth: Double) -> Bool {
        containerWidth > 0 && textWidth > containerWidth + 0.5
    }

    /// Seconds from one start of a hold to the next.
    static func loopDuration(
        textWidth: Double,
        speed: Double = MarqueeLogic.speed,
        hold: TimeInterval = MarqueeLogic.hold,
        gap: Double = MarqueeLogic.gap
    ) -> TimeInterval {
        guard speed > 0, textWidth > 0 else { return 0 }
        return max(0, hold) + (textWidth + max(0, gap)) / speed
    }

    /// Horizontal offset (points, `<= 0`) at `elapsed` seconds after the loop began. A
    /// copy of the text drawn at `+(textWidth + gap)` makes the wrap seamless: at the end
    /// of the travel that copy sits exactly where the original began.
    static func offset(
        textWidth: Double,
        containerWidth: Double,
        elapsed: TimeInterval,
        speed: Double = MarqueeLogic.speed,
        hold: TimeInterval = MarqueeLogic.hold,
        gap: Double = MarqueeLogic.gap
    ) -> Double {
        guard speed > 0,
              textWidth.isFinite, containerWidth.isFinite, elapsed.isFinite,
              overflows(textWidth: textWidth, containerWidth: containerWidth)
        else { return 0 }
        let loop = loopDuration(textWidth: textWidth, speed: speed, hold: hold, gap: gap)
        guard loop > 0 else { return 0 }
        let phase = max(0, elapsed).truncatingRemainder(dividingBy: loop)
        let held = max(0, hold)
        guard phase > held else { return 0 }
        return -(phase - held) * speed
    }

    /// The window fades its leading edge only once the text has left the start, so the
    /// first letters stay crisp during the hold.
    static func fadesLeadingEdge(offset: Double) -> Bool {
        offset < -0.5
    }
}
