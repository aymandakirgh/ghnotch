import Foundation

/// How long each transient state stays up before auto-dismissing. Injected into
/// the machine so tests (and later Settings) can tune them; one place, no
/// scattered literals.
struct TransientDurations: Equatable {
    var peek: TimeInterval = 2.0
    var hud: TimeInterval = 1.5
    var activity: TimeInterval = 5.0

    static let standard = TransientDurations()
}

/// Result of feeding one event to the machine.
struct NotchTransition: Equatable {
    /// The state to present next (may equal the current state — a no-op).
    let next: NotchState
    /// Non-nil: (re)start the auto-dismiss timer for `next`'s transient with
    /// this duration. nil while `next` is a transient: leave any running timer
    /// untouched. nil otherwise: no timer.
    let autoDismissAfter: TimeInterval?
}

/// Pure transition table for the notch panel. No AppKit, no timers, no side
/// effects — `NotchViewModel` owns the clock and feeds `timeout` events back in.
///
/// Priority rules (docs/PARITY-ROADMAP.md §2.1):
/// - hud > activity > peek: a higher-priority transient replaces a lower one;
///   a lower-priority post is ignored while a higher one is showing. (v0.7's
///   ActivityCenter re-posts activities that lost to a hud.)
/// - `expanded` outranks all transients: nothing interrupts the open panel.
/// - `pinned` suppresses `hoverExit`/`clickAway` collapse; `escape` always wins.
/// - A `resting` activity (music) is the state the island returns to instead of
///   collapsing: it never times out, a peek may play over it, and every route to
///   "collapsed" lands on it while it is set.
/// - A `timeout` only dismisses the transient kind that started it, so a stale
///   timer can never kill a state it didn't schedule.
enum NotchStateMachine {

    static func transition(
        from state: NotchState,
        on event: NotchEvent,
        pinned: Bool = false,
        durations: TransientDurations = .standard,
        resting: ActivityID? = nil
    ) -> NotchTransition {
        switch event {
        case .hudEvent, .activityPosted, .peekPosted:
            return transitionForPost(event, from: state, durations: durations, resting: resting)
        case .activityDismissed(let id):
            return transitionForActivityDismissed(id, from: state, resting: resting)
        case .timeout(let kind):
            return transitionForTimeout(kind, from: state, resting: resting)
        case .hoverEnter, .tap:
            return transitionForOpen(event, from: state)
        case .escape, .hoverExit, .clickAway:
            return transitionForClose(event, from: state, pinned: pinned, resting: resting)
        case .swipe(let direction):
            return transitionForSwipe(direction, from: state, pinned: pinned, resting: resting)
        }
    }

    /// Where "close" lands: the resting activity when there is one, else collapsed.
    private static func restState(_ resting: ActivityID?) -> NotchState {
        resting.map(NotchState.activity) ?? .collapsed
    }

    /// A move to the rest state, or a no-op when already there.
    private static func settle(from state: NotchState, resting: ActivityID?) -> NotchTransition {
        let target = restState(resting)
        return state == target ? stay(state) : NotchTransition(next: target, autoDismissAfter: nil)
    }

    // MARK: - Event families

    /// Transient posts, applying the hud > activity > peek priority ladder.
    private static func transitionForPost(
        _ event: NotchEvent,
        from state: NotchState,
        durations: TransientDurations,
        resting: ActivityID?
    ) -> NotchTransition {
        switch event {
        case .hudEvent(let kind):
            if case .expanded = state { return stay(state) }
            return NotchTransition(next: .hud(kind), autoDismissAfter: durations.hud)
        case .activityPosted(let id):
            switch state {
            case .expanded, .hud:
                return stay(state)
            case .collapsed, .peek, .activity:
                // The resting activity stays up until it is dismissed.
                let after = id == resting ? nil : durations.activity
                return NotchTransition(next: .activity(id), autoDismissAfter: after)
            }
        case .peekPosted(let content):
            switch state {
            case .collapsed, .peek:
                return NotchTransition(next: .peek(content), autoDismissAfter: content.duration ?? durations.peek)
            case .activity(let current) where current == resting:
                return NotchTransition(next: .peek(content), autoDismissAfter: content.duration ?? durations.peek)
            case .expanded, .hud, .activity:
                return stay(state)
            }
        default:
            return stay(state) // not a post event; unreachable from transition()
        }
    }

    private static func transitionForActivityDismissed(
        _ id: ActivityID,
        from state: NotchState,
        resting: ActivityID?
    ) -> NotchTransition {
        if case .activity(let current) = state, current == id {
            // Dismissing the resting activity itself leaves nothing to rest on.
            return NotchTransition(next: restState(resting == id ? nil : resting), autoDismissAfter: nil)
        }
        return stay(state)
    }

    private static func transitionForTimeout(
        _ kind: TransientKind,
        from state: NotchState,
        resting: ActivityID?
    ) -> NotchTransition {
        switch (state, kind) {
        case (.activity(let id), .activity) where id == resting:
            return stay(state) // the resting activity never times out
        case (.peek, .peek), (.hud, .hud), (.activity, .activity):
            return NotchTransition(next: restState(resting), autoDismissAfter: nil)
        default:
            return stay(state) // stale timer — never dismiss a different state
        }
    }

    private static func transitionForOpen(
        _ event: NotchEvent,
        from state: NotchState
    ) -> NotchTransition {
        switch event {
        case .hoverEnter:
            switch state {
            case .collapsed, .peek, .activity:
                return NotchTransition(next: .expanded, autoDismissAfter: nil)
            case .hud, .expanded:
                // Hovering a hud must not yank the panel open mid volume-change.
                return stay(state)
            }
        case .tap:
            if case .expanded = state { return stay(state) }
            return NotchTransition(next: .expanded, autoDismissAfter: nil)
        default:
            return stay(state) // not an open event; unreachable from transition()
        }
    }

    private static func transitionForClose(
        _ event: NotchEvent,
        from state: NotchState,
        pinned: Bool,
        resting: ActivityID?
    ) -> NotchTransition {
        switch event {
        case .escape:
            return settle(from: state, resting: resting)
        case .hoverExit, .clickAway:
            if case .expanded = state, !pinned {
                return settle(from: state, resting: resting)
            }
            return stay(state)
        default:
            return stay(state) // not a close event; unreachable from transition()
        }
    }

    private static func transitionForSwipe(
        _ direction: SwipeDirection,
        from state: NotchState,
        pinned: Bool,
        resting: ActivityID?
    ) -> NotchTransition {
        switch direction {
        case .down:
            if case .expanded = state { return stay(state) }
            return NotchTransition(next: .expanded, autoDismissAfter: nil)
        case .up:
            switch state {
            case .collapsed:
                return stay(state)
            case .expanded:
                // A stray swipe while typing must not close the command bar.
                return pinned ? stay(state) : settle(from: state, resting: resting)
            case .peek, .hud, .activity:
                return settle(from: state, resting: resting)
            }
        case .left, .right:
            return stay(state) // reserved: v0.5 track skip / tab switch
        }
    }

    private static func stay(_ state: NotchState) -> NotchTransition {
        NotchTransition(next: state, autoDismissAfter: nil)
    }
}
