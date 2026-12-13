import SwiftUI

/// The answer as it streams in. Everything older than the fade window is one plain `Text`;
/// each chunk that arrived inside the window is drawn by its own layer of the same text
/// (all other glyphs clear, so the layers line up exactly) that fades and un-blurs in.
/// The cost is one extra `Text` per chunk in flight, not one view per character.
struct StreamingAnswerView: View {
    let rendered: AttributedString
    let runs: ChunkRuns
    let chunkCount: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tick = 0
    @State private var contentHeight: CGFloat = 0

    /// The answer scrolls past this height instead of growing the panel.
    static let maxHeight: CGFloat = 168

    var body: some View {
        _ = tick
        let total = rendered.characters.count
        let live = reduceMotion ? [] : runs.live(
            at: MotionClock.uptime(),
            window: MotionTuning.chunkFadeDuration,
            total: total
        )
        let ranges = live.map(\.range)
        return ScrollView(.vertical) {
            ZStack(alignment: .topLeading) {
                layer(AIAnswerText.hiding(rendered, hidden: ranges, color: NotchPalette.textPrimary))
                ForEach(live) { run in
                    FreshChunkLayer(
                        text: AIAnswerText.masked(rendered, visible: [run.range], color: NotchPalette.textPrimary)
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .frame(height: min(contentHeight, Self.maxHeight))
        .mask(topFade)
        .layoutProbe("cmd.answer", kind: .window, font: AIAnswerText.role.probeFont)
        // The first line's baseline, so the badge and the action buttons beside the answer
        // share it (a scroll view has none of its own).
        .alignmentGuide(.firstTextBaseline) { _ in AIAnswerText.role.ascender }
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.never)
        // Re-evaluate once the last chunk's window is over, so its layer hands over to the base text.
        .task(id: chunkCount) {
            await MotionClock.sleep(MotionTuning.chunkFadeDuration + 0.03)
            guard !Task.isCancelled else { return }
            tick &+= 1
        }
    }

    /// A line scrolled half out of the window would show as a thin row of glyph remnants under
    /// the field; once the answer outgrows the window its top edge fades instead.
    private var topFade: some View {
        let fade = contentHeight > Self.maxHeight ? NotchSpacing.s : 0
        return VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: fade)
            Rectangle().fill(.black)
        }
    }

    private func layer(_ text: AttributedString) -> some View {
        Text(text)
            .notchType(AIAnswerText.role)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// One chunk's layer: invisible and blurred when it appears, then eased in.
private struct FreshChunkLayer: View {
    let text: AttributedString
    @State private var arrived = false

    var body: some View {
        Text(text)
            .notchType(AIAnswerText.role)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .modifier(ChunkReveal(progress: arrived ? 1 : 0))
            .onAppear { withAnimation(NotchMotion.chunkIn) { arrived = true } }
    }
}

/// Fade and un-blur on one animatable value, so a single ease drives both and every frame
/// can be sampled by `MotionLog`.
struct ChunkReveal: ViewModifier, Animatable {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        #if DEBUG
        if MotionLog.isEnabled {
            MotionLog.sample("chunk", [progress])
        }
        #endif
        return content
            .blur(radius: max(0, 1 - progress) * MotionTuning.chunkBlur)
            .opacity(min(1, max(0, progress)))
    }
}
