import SwiftUI

/// Maps `MotionTuning`'s pure spring specs onto SwiftUI and decides which role a
/// state change uses. No spring or duration literal lives anywhere else in the notch UI
/// (docs/PARITY-ROADMAP.md §2.2).
enum NotchMotion {

    /// The spring for a role.
    static func spring(for role: MotionRole) -> Animation {
        MotionClock.paced(rawSpring(for: role))
    }

    private static func rawSpring(for role: MotionRole) -> Animation {
        let spec = MotionTuning.spec(for: role)
        return .spring(response: spec.response, dampingFraction: spec.dampingFraction)
    }

    /// The animation for a role, honoring Reduce Motion: springs collapse to a short
    /// ease so the island never bounces for motion-sensitive users.
    static func animation(for role: MotionRole, reduceMotion: Bool) -> Animation {
        reduceMotion ? reducedMotion : spring(for: role)
    }

    /// Reduce Motion: no overshoot, a short ease.
    static let reducedMotion = MotionClock.paced(.easeOut(duration: MotionTuning.reduceMotionDuration))

    /// Content arrives a beat after the shell starts moving, so the shell leads.
    static func contentInAnimation(reduceMotion: Bool) -> Animation {
        reduceMotion ? reducedMotion : MotionClock.paced(rawSpring(for: .contentIn).delay(MotionTuning.contentInDelay))
    }

    /// Content leaves at once, on its own (faster) spring.
    static func contentOutAnimation(reduceMotion: Bool) -> Animation {
        animation(for: .contentOut, reduceMotion: reduceMotion)
    }

    /// Hover shadow fade (a fixed 300 ms ease, not a spring: a shadow must not overshoot).
    static let shadowFade = MotionClock.paced(.easeOut(duration: MotionTuning.hoverShadowFade))

    /// A streamed chunk of an AI answer materialising (fixed ease, a fade must not overshoot).
    static let chunkIn = MotionClock.paced(.easeOut(duration: MotionTuning.chunkFadeDuration))

    /// Micro-interactions (hover highlights, icon scale).
    static let micro = MotionClock.paced(.easeOut(duration: MotionTuning.microDuration))

    /// Default dwell before a hover on the notch expands the panel — kills
    /// accidental expansions from the pointer crossing the screen top.
    /// Settings (slice E) exposes 0.1–0.3s.
    static let defaultHoverDwell: TimeInterval = 0.15

    // MARK: - Role selection

    /// How big a state's island is, coarsely: collapsed < transient < expanded.
    private enum Rank: Int, Comparable {
        case collapsed
        case transient
        case expanded

        static func < (lhs: Rank, rhs: Rank) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    private static func rank(_ state: NotchState) -> Rank {
        switch state {
        case .collapsed: return .collapsed
        case .peek, .hud, .activity: return .transient
        case .expanded: return .expanded
        }
    }

    private static func isActivity(_ state: NotchState) -> Bool {
        if case .activity = state { return true }
        return false
    }

    /// Which spring a transition between two states uses.
    ///
    /// - Into a larger island: `open`, except an activity appearing from collapsed, which
    ///   is `widen` (the island only gains width and a sliver of height).
    /// - Into collapsed: `close`, except from an activity, which is `retract`.
    /// - Expanded down to a transient: `close`.
    /// - Between transients: `widen`. The activity island is the narrowest transient (its
    ///   wings are `activityWingWidth`), so a peek or hud leaving it only ever grows, and
    ///   the way back is the same spring.
    /// - Same state: `widen` (nothing to animate; any role would do).
    static func role(from old: NotchState, to new: NotchState) -> MotionRole {
        let oldRank = rank(old)
        let newRank = rank(new)
        if newRank > oldRank {
            if newRank == .transient, isActivity(new) { return .widen }
            return .open
        }
        if newRank < oldRank {
            if newRank == .collapsed, isActivity(old) { return .retract }
            return .close
        }
        return .widen
    }

    // MARK: - Pointer micro-interactions

    /// Scale of the whole island for the pointer state. Collapsed never scales: it is
    /// the menu-bar strip, and its hit regions must stay put.
    static func islandScale(for state: NotchState, pointerInside: Bool, pressed: Bool) -> CGFloat {
        guard state != .collapsed else { return 1 }
        if pressed { return CGFloat(MotionTuning.pressScale) }
        return pointerInside ? CGFloat(MotionTuning.hoverScale) : 1
    }
}
