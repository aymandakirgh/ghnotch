import SwiftUI

// The answer's lifecycle on the island (see `AIActivityLogic`).
extension NotchView {
    var isAIPeek: Bool {
        if case .peek(let content) = viewModel.state { return content.isAIAnswer }
        return false
    }

    /// Feed the answer's lifecycle to the island: an answer in flight becomes its activity,
    /// a finished one peeks its first line.
    func applyAnswerActivity(
        from old: CommandBarViewModel.StreamPhase,
        to new: CommandBarViewModel.StreamPhase
    ) {
        let effects = AIActivityLogic.effects(
            from: AIActivityLogic.phase(of: old),
            to: AIActivityLogic.phase(of: new),
            hasAnswer: commandBar.hasAnswer
        )
        for effect in effects {
            viewModel.applyAI(effect, answerLine: commandBar.answerFirstLine)
        }
    }
}
