import SwiftUI

/// A light sweeping along the input field's border while the model thinks. Reduce Motion:
/// a static tint, no movement.
struct ThinkingBorder: View {
    let cornerRadius: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let lineWidth: CGFloat = 1.5
    /// Width of the highlight, as a fraction of the field.
    static let bandFraction: CGFloat = 0.38

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.strokeBorder(NotchPalette.accent(NotchPalette.Level.accentTrace), lineWidth: Self.lineWidth)
            if !reduceMotion {
                TimelineView(.animation) { context in
                    sweep(shape: shape, phase: SweepLogic.phase(
                        at: MotionClock.date(context.date).timeIntervalSinceReferenceDate,
                        period: MotionTuning.thinkingSweepPeriod
                    ))
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func sweep(shape: RoundedRectangle, phase: Double) -> some View {
        #if DEBUG
        if MotionLog.isEnabled { MotionLog.sample("thinking", [phase]) }
        #endif
        return GeometryReader { proxy in
            let band = proxy.size.width * Self.bandFraction
            let travel = proxy.size.width + band
            LinearGradient(
                colors: [.clear, NotchPalette.accent(NotchPalette.Level.accentSweep), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: band)
            .offset(x: -band + travel * phase)
        }
        .mask(shape.strokeBorder(Color.white, lineWidth: Self.lineWidth))
    }
}

/// "Thinking" with a highlight running through the letters. Reduce Motion: plain text.
struct ThinkingLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let title = "Thinking"
    private static let font = NotchType.Role.callout.font
    private static let bandFraction: CGFloat = 0.5

    var body: some View {
        if reduceMotion {
            Text(Self.title)
                .font(Self.font)
                .foregroundStyle(NotchPalette.textSecondary)
        } else {
            TimelineView(.animation) { context in
                let phase = SweepLogic.phase(
                    at: MotionClock.date(context.date).timeIntervalSinceReferenceDate,
                    period: MotionTuning.thinkingSweepPeriod
                )
                Text(Self.title)
                    .font(Self.font)
                    .foregroundStyle(NotchPalette.textTertiary)
                    .overlay {
                        Text(Self.title)
                            .font(Self.font)
                            .foregroundStyle(NotchPalette.textPrimary)
                            .mask {
                                GeometryReader { proxy in
                                    let band = proxy.size.width * Self.bandFraction
                                    let travel = proxy.size.width + band
                                    LinearGradient(
                                        colors: [.clear, .white, .clear],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                    .frame(width: band)
                                    .offset(x: -band + travel * phase)
                                }
                            }
                    }
            }
        }
    }
}
