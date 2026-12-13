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
            at: ProcessInfo.processInfo.systemUptime,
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
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.never)
        // Re-evaluate once the last chunk's window is over, so its layer hands over to the base text.
        .task(id: chunkCount) {
            try? await Task.sleep(nanoseconds: UInt64((MotionTuning.chunkFadeDuration + 0.03) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            tick &+= 1
        }
    }

    private func layer(_ text: AttributedString) -> some View {
        Text(text)
            .font(AIAnswerText.font)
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
            .font(AIAnswerText.font)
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
