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
                .layoutProbe("wing.leading", kind: .box)
                .padding(.leading, Self.inset)
                .frame(width: wingWidth, alignment: .leading)
            Color.clear.frame(width: notchWidth)
            VisualizerBarsView(
                isPlaying: store.state.isPlaying,
                tint: (store.accent ?? .white).color,
                height: Self.tile - 6
            )
            .layoutProbe("wing.trailing", kind: .symbol)
            .padding(.trailing, Self.inset + 2)
            .frame(width: wingWidth, alignment: .trailing)
        }
        .frame(height: bandHeight)
    }

    static let tile: CGFloat = 22
    static let inset: CGFloat = 12
}

/// The track-change peek: the notch band stays empty at the top and a row below it holds
/// the art tile and a left-aligned title over artist column, each a marquee (with its edge
/// fade) when it does not fit. The island is sized to that row by `NotchLayout`.
struct NowPlayingPeekView: View {
    let store: NowPlayingStore
    let bandHeight: CGFloat
    let metrics: NotchLayout.Metrics

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: bandHeight)
            HStack(spacing: metrics.peekArtGap) {
                ArtworkTile(image: store.artwork, size: metrics.peekArtSize)
                    .layoutProbe("peek.art", kind: .box)
                VStack(alignment: .leading, spacing: 1) {
                    MarqueeText(
                        text: store.state.title ?? "",
                        font: PeekTextMeasure.titleFont,
                        color: NotchPalette.textPrimary
                    )
                    .layoutProbe("peek.title", kind: .box)
                    MarqueeText(
                        text: store.state.artist ?? "",
                        font: PeekTextMeasure.artistFont,
                        color: NotchPalette.textSecondary
                    )
                    .layoutProbe("peek.subtitle", kind: .box)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, metrics.peekInset)
            .frame(height: metrics.peekRowHeight)
        }
    }
}

/// Natural width of the peek's two text lines, in the same fonts the row draws them in.
enum PeekTextMeasure {
    static let titleFont = Font.system(size: 11, weight: .semibold)
    static let artistFont = Font.system(size: 10, weight: .regular)

    /// The wider of the two lines, rounded up with a point of slack so a fitting line is
    /// never mistaken for an overflowing one by the marquee.
    static func width(title: String?, artist: String?) -> CGFloat {
        let title = measure(title ?? "", NSFont.systemFont(ofSize: 11, weight: .semibold))
        let artist = measure(artist ?? "", NSFont.systemFont(ofSize: 10, weight: .regular))
        return (max(title, artist) + 1).rounded(.up)
    }

    private static func measure(_ text: String, _ font: NSFont) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return (text as NSString).size(withAttributes: [.font: font]).width
    }
}
