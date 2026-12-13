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
            Image(systemName: transientSymbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(NotchPalette.textPrimary)
                .frame(width: size.width, height: size.height, alignment: .bottom)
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
