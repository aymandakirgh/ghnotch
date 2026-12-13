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
            .padding(.trailing, Self.inset)
            .frame(width: wingWidth, alignment: .trailing)
        }
        .frame(height: bandHeight)
    }

    static let tile: CGFloat = 22
    static let inset: CGFloat = NotchSpacing.islandInset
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
            HStack(spacing: NotchSpacing.inline) {
                ArtworkTile(image: store.artwork, size: metrics.peekArtSize)
                    .layoutProbe("peek.art", kind: .box)
                VStack(alignment: .leading, spacing: NotchSpacing.line) {
                    MarqueeText(
                        text: store.state.title ?? "",
                        role: PeekTextMeasure.titleRole,
                        color: NotchPalette.textPrimary
                    )
                        .layoutProbe("peek.title", kind: .box)
                    // No artist, no second line: the title then centres on the art by itself.
                    if let artist = store.state.artist, !artist.isEmpty {
                        MarqueeText(
                            text: artist,
                            role: PeekTextMeasure.artistRole,
                            color: NotchPalette.textSecondary
                        )
                            .layoutProbe("peek.subtitle", kind: .box)
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, metrics.peekInset)
            .padding(.top, NotchSpacing.s)
            .frame(height: metrics.peekRowHeight, alignment: .top)
        }
    }
}

/// Natural width of the peek's two text lines, in the same roles the row draws them in.
enum PeekTextMeasure {
    static let titleRole = NotchType.Role.label
    static let artistRole = NotchType.Role.micro

    /// The wider of the two lines, rounded up with a point of slack so a fitting line is
    /// never mistaken for an overflowing one by the marquee.
    static func width(title: String?, artist: String?) -> CGFloat {
        let title = measure(title ?? "", titleRole.nsFont)
        let artist = measure(artist ?? "", artistRole.nsFont)
        return (max(title, artist) + 1).rounded(.up)
    }

    private static func measure(_ text: String, _ font: NSFont) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return (text as NSString).size(withAttributes: [.font: font]).width
    }
}
