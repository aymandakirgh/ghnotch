import SwiftUI

/// The now-playing activity on the widened island: the art tile in the left wing, the
/// bars in the right wing, the camera notch between them. Laid out at the island's final
/// size and revealed by the shell, like every other staged content.
struct NowPlayingActivityView: View {
    let store: NowPlayingStore
    let notchWidth: CGFloat
    let wingWidth: CGFloat
    let bandHeight: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            ArtworkTile(image: store.artwork, size: Self.tile)
                .padding(.leading, Self.inset)
                .frame(width: wingWidth, alignment: .leading)
            Color.clear.frame(width: notchWidth)
            VisualizerBarsView(
                isPlaying: store.state.isPlaying,
                tint: (store.accent ?? .white).color,
                height: Self.tile - 6
            )
            .padding(.trailing, Self.inset + 2)
            .frame(width: wingWidth, alignment: .trailing)
        }
        .frame(height: bandHeight)
    }

    static let tile: CGFloat = 22
    static let inset: CGFloat = 12
}

/// The track-change peek: art in the left wing, title over artist in the right wing, each
/// a marquee when it does not fit.
struct NowPlayingPeekView: View {
    let store: NowPlayingStore
    let notchWidth: CGFloat
    let wingWidth: CGFloat
    let bandHeight: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            ArtworkTile(image: store.artwork, size: Self.tile)
                .padding(.leading, Self.inset)
                .frame(width: wingWidth, alignment: .leading)
            Color.clear.frame(width: notchWidth)
            VStack(alignment: .leading, spacing: 1) {
                MarqueeText(
                    text: store.state.title ?? "",
                    font: .system(size: 11, weight: .semibold),
                    color: .white
                )
                MarqueeText(
                    text: store.state.artist ?? "",
                    font: .system(size: 10, weight: .regular),
                    color: .white.opacity(0.6)
                )
            }
            .padding(.leading, 4)
            .padding(.trailing, Self.inset + 2)
            .frame(width: wingWidth, alignment: .leading)
        }
        .frame(height: bandHeight)
    }

    static let tile: CGFloat = 26
    static let inset: CGFloat = 12
}
