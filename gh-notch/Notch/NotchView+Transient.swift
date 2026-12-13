import SwiftUI

// What the transient islands (music, answer, hud) draw inside the shell.
extension NotchView {
    @ViewBuilder
    func transientContent(size: CGSize) -> some View {
        let band = viewModel.collapsedNotchHeight
        let notchWidth = viewModel.collapsedNotchWidth
        let wing = max(0, (size.width - notchWidth) / 2)
        switch viewModel.state {
        case .activity(ActivityID.nowPlaying):
            NowPlayingActivityView(store: nowPlaying, notchWidth: notchWidth, wingWidth: wing, bandHeight: band)
                .transition(.opacity)
        case .activity(ActivityID.ai):
            AIActivityView(commandBar: commandBar, notchWidth: notchWidth, wingWidth: wing, bandHeight: band)
                .transition(.opacity)
        case .peek(let content) where content.isAIAnswer:
            AIAnswerPeekView(
                firstLine: commandBar.answerFirstLine,
                bandHeight: band,
                metrics: (viewModel.layout?.metrics ?? .standard)
            )
            .transition(.opacity)
        case .peek(let content) where content.isNowPlaying:
            NowPlayingPeekView(
                store: nowPlaying,
                bandHeight: band,
                metrics: (viewModel.layout?.metrics ?? .standard)
            )
            .transition(.opacity)
        default:
            // A placeholder glyph in the right wing, centred on the band and `islandInset`
            // from the island side, so it never sits behind the camera housing.
            HStack(spacing: 0) {
                Color.clear.frame(width: wing + notchWidth)
                Image(systemName: transientSymbol)
                    .font(.system(size: NotchType.Symbol.regular, weight: .semibold))
                    .foregroundStyle(NotchPalette.textPrimary)
                    .layoutProbe("wing.glyph", kind: .symbol)
                    .padding(.trailing, NotchSpacing.islandInset)
                    .frame(width: wing, alignment: .trailing)
            }
            .frame(height: band)
            .transition(.opacity)
        }
    }

    var transientSymbol: String {
        switch viewModel.state {
        case .hud(.volume): return "speaker.wave.2.fill"
        case .hud(.brightness): return "sun.max.fill"
        case .hud(.keyboardBacklight): return "keyboard"
        case .hud(.capsLock): return "capslock.fill"
        case .hud(.charging): return "bolt.fill"
        case .activity: return "circle.hexagongrid.fill"
        case .peek: return "music.note"
        case .collapsed, .expanded: return "circle"
        }
    }
}
