import SwiftUI

/// One line of text that scrolls when it does not fit: rests at the start, ticks left
/// through itself and a gap, wraps, rests again (`MarqueeLogic`). Fitting text sits still.
/// The window fades at its edges so letters do not get cut mid-glyph.
struct MarqueeText: View {
    let text: String
    var role: NotchType.Role = .callout
    var color: Color = NotchPalette.textPrimary

    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var started = MotionClock.now()

    private var overflows: Bool {
        MarqueeLogic.overflows(textWidth: Double(textWidth), containerWidth: Double(containerWidth))
    }

    var body: some View {
        TimelineView(.animation(paused: !overflows)) { context in
            let offset = overflows ? CGFloat(MarqueeLogic.offset(
                textWidth: Double(textWidth),
                containerWidth: Double(containerWidth),
                elapsed: MotionClock.date(context.date).timeIntervalSince(started)
            )) : 0
            HStack(spacing: CGFloat(MarqueeLogic.gap)) {
                line
                if overflows { line }
            }
            .offset(x: offset)
            // minWidth 0: without it the frame adopts the width of the fixed-size line and a long
            // title widens the whole panel instead of scrolling.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .mask(edgeFade(leading: MarqueeLogic.fadesLeadingEdge(offset: Double(offset))))
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
        .onChange(of: text) { started = MotionClock.now() }
        .onChange(of: overflows) { started = MotionClock.now() }
        .accessibilityElement()
        .accessibilityLabel(text)
    }

    private var line: some View {
        Text(text)
            .font(role.font)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                // The second copy reports the same width; only the first one feeds the state.
                if abs(width - textWidth) > 0.5 { textWidth = width }
            }
    }

    /// Opaque in the middle, soft at the ends that have somewhere to scroll to.
    @ViewBuilder
    private func edgeFade(leading: Bool) -> some View {
        if overflows {
            HStack(spacing: 0) {
                LinearGradient(colors: [leading ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: CGFloat(MarqueeLogic.fadeWidth))
                Rectangle().fill(.black)
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: CGFloat(MarqueeLogic.fadeWidth))
            }
        } else {
            Rectangle().fill(.black)
        }
    }
}
