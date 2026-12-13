import Foundation

/// Whether the command bar has an answer on its way, as far as the island cares.
enum AIActivityPhase: Equatable {
    case idle
    /// Request sent: thinking, then streaming.
    case running
    case finished
    case failed
}

/// What the island should do when the answer's phase changes.
enum AIActivityEffect: Equatable {
    /// An answer is on its way: it becomes the island's resting activity.
    case activate
    /// The answer is complete: peek its first line, then settle.
    case complete
    /// Cancelled or failed: drop the activity.
    case deactivate
}

enum AIActivityLogic {

    /// How long the finished-answer peek stays up.
    static let peekDuration: TimeInterval = 4.0

    /// Second line of the peek, under the answer's first line.
    static let peekCaption = "Answer ready"

    static func phase(of stream: CommandBarViewModel.StreamPhase) -> AIActivityPhase {
        switch stream {
        case .idle: return .idle
        case .thinking, .streaming: return .running
        case .done: return .finished
        case .error: return .failed
        }
    }

    /// Effects of moving from `old` to `new`. Thinking turning into streaming is one
    /// running answer, so it changes nothing; the orb itself reacts to chunks.
    static func effects(from old: AIActivityPhase, to new: AIActivityPhase, hasAnswer: Bool) -> [AIActivityEffect] {
        switch (old, new) {
        case (.running, .running):
            return []
        case (_, .running):
            return [.activate]
        case (.running, .finished):
            return hasAnswer ? [.complete] : [.deactivate]
        case (.running, .idle), (.running, .failed):
            return [.deactivate]
        default:
            return []
        }
    }
}

/// Which activity the island rests on when several want to. An answer in flight wins
/// over music; music comes back the moment the answer is done.
enum ActivityPriority {
    static func resting(ai: Bool, base: ActivityID?) -> ActivityID? {
        ai ? .ai : base
    }
}

extension ActivityID {
    /// The resting activity an answer in flight owns.
    static let ai = ActivityID(raw: "ai")
}

extension PeekContent {
    private static let aiPrefix = "ai:"

    /// The finished-answer peek. The token keys timer restarts, as the music peek's id does.
    static func aiAnswer(token: Int) -> PeekContent {
        PeekContent(id: aiPrefix + String(token), duration: AIActivityLogic.peekDuration)
    }

    var isAIAnswer: Bool { id.hasPrefix(Self.aiPrefix) }

    /// Peeks drawn as a content row below the notch band (art tile, two text lines).
    var usesRowLayout: Bool { isNowPlaying || isAIAnswer }
}
