import Foundation

/// Keys the command bar's input reacts to.
enum CommandBarKey: Equatable {
    case up
    case down
    case escape
}

enum CommandBarKeyAction: Equatable {
    case historyPrevious
    case historyNext
    /// Esc while an answer is on its way: stop it, keep the panel open.
    case cancelStream
    /// Esc with nothing running: the panel closes.
    case collapse
}

enum CommandBarKeyLogic {
    static func action(for key: CommandBarKey, isBusy: Bool) -> CommandBarKeyAction {
        switch key {
        case .up: return .historyPrevious
        case .down: return .historyNext
        case .escape: return isBusy ? .cancelStream : .collapse
        }
    }
}
