import SwiftUI

/// The small glowing orb of the AI surfaces. Breathes while thinking, swells per chunk
/// while streaming, stays still at rest (and always under Reduce Motion).
struct AIOrbView: View {
    let mode: OrbMode
    let chunkCount: Int
    var diameter: CGFloat = 10

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastChunk: TimeInterval = -.infinity

    var body: some View {
        if reduceMotion || mode == .rest {
            orb(OrbLogic.frame(mode: .rest, time: 0, sincePulse: 0))
        } else {
            TimelineView(.animation) { context in
                let now = MotionClock.date(context.date).timeIntervalSinceReferenceDate
                orb(OrbLogic.frame(mode: mode, time: now, sincePulse: now - lastChunk))
            }
            .onChange(of: chunkCount) { _, _ in lastChunk = MotionClock.now().timeIntervalSinceReferenceDate }
        }
    }

    private func orb(_ frame: OrbFrame) -> some View {
        #if DEBUG
        if MotionLog.isEnabled { MotionLog.sample("orb", [frame.scale, frame.glow]) }
        #endif
        let range = NotchPalette.Level.orbGlowMax - NotchPalette.Level.orbGlowMin
        let glow = NotchPalette.Level.orbGlowMin + range * frame.glow
        return ZStack {
            Circle()
                .fill(NotchPalette.accent())
                .frame(width: diameter, height: diameter)
                .blur(radius: diameter * 0.55)
                .opacity(glow)
            Circle()
                .fill(RadialGradient(
                    colors: [NotchPalette.accentCore, NotchPalette.accent()],
                    center: .center,
                    startRadius: 0,
                    endRadius: diameter / 2
                ))
                .frame(width: diameter, height: diameter)
        }
        .scaleEffect(frame.scale)
    }
}

/// The collapsed island while an answer is on its way: the orb in the right wing, the
/// camera notch between the wings, the left wing empty.
struct AIActivityView: View {
    let commandBar: CommandBarViewModel
    let notchWidth: CGFloat
    let wingWidth: CGFloat
    let bandHeight: CGFloat

    static let inset: CGFloat = NotchSpacing.islandInset

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: wingWidth)
            Color.clear.frame(width: notchWidth)
            AIOrbView(mode: commandBar.isStreaming ? .streaming : .thinking, chunkCount: commandBar.chunkCount)
                .layoutProbe("wing.trailing", kind: .symbol)
                .padding(.trailing, Self.inset)
                .frame(width: wingWidth, alignment: .trailing)
        }
        .frame(height: bandHeight)
    }
}

/// The finished-answer peek, in the same row layout as the track-change peek: a tile with
/// the orb, then the answer's first line over a caption.
struct AIAnswerPeekView: View {
    let firstLine: String
    let bandHeight: CGFloat
    let metrics: NotchLayout.Metrics

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: bandHeight)
            HStack(spacing: NotchSpacing.inline) {
                ZStack {
                    RoundedRectangle(cornerRadius: metrics.peekArtSize * 0.22, style: .continuous)
                        .fill(NotchPalette.tileFill)
                    AIOrbView(mode: .rest, chunkCount: 0)
                }
                .frame(width: metrics.peekArtSize, height: metrics.peekArtSize)
                .layoutProbe("peek.art", kind: .box)
                VStack(alignment: .leading, spacing: NotchSpacing.line) {
                    Text(firstLine)
                        .font(PeekTextMeasure.titleRole.font)
                        .foregroundStyle(NotchPalette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutProbe("peek.title", kind: .box)
                    Text(AIActivityLogic.peekCaption)
                        .font(PeekTextMeasure.artistRole.font)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .lineLimit(1)
                        .layoutProbe("peek.subtitle", kind: .box)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, metrics.peekInset)
            .padding(.top, NotchSpacing.s)
            .frame(height: metrics.peekRowHeight, alignment: .top)
        }
    }
}
