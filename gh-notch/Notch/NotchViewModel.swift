import AppKit
import Observation
import SwiftUI

/// Observable state for the notch panel, driven by `NotchStateMachine`.
///
/// All UI inputs and feature posts funnel through `handle(_:)`; this class owns
/// the auto-dismiss clock the (pure) machine schedules, the sampled geometry,
/// and the pin set. The panel window reads `layout` for its one pre-sized
/// envelope; the SwiftUI layer reads `state` + `islandSize(for:)` and animates
/// between island sizes — the window itself never resizes on state changes.
@MainActor
@Observable
final class NotchViewModel {

    /// Current presentation state. Mutate only via `handle(_:)`.
    private(set) var state: NotchState = .collapsed

    /// The latest geometry sampled from the panel's screen. `nil` before the
    /// first sample (e.g. headless boot); the panel skips positioning until set.
    private(set) var geometry: NotchGeometry?

    /// Frame of the screen hosting this panel (AppKit coordinates).
    private(set) var screenFrame: CGRect = .zero

    /// User override for notch width (Settings → General; slice E adds the UI).
    var notchWidthOverride: CGFloat?

    /// Features that must keep the expanded panel open register a reason here
    /// via `setPin`. Pinned suppresses hoverExit/clickAway collapse.
    private(set) var pinReasons: Set<PinReason> = []

    /// Measured height of the expanded content (the view reports it; drives the
    /// expanded island height and the panel's interactive-rect hit testing).
    /// Starts at a sane default so the first expansion isn't a zero-height flash.
    var expandedContentHeight: CGFloat = 360

    /// Natural width of the track-change peek's longer text line, reported by the view
    /// (it knows the track); sizes the peek island and its hit rect.
    var peekTextWidth: CGFloat = 0

    /// Whether the pointer is over the (non-collapsed) island. Set by the view's hover
    /// tracking, or by the DEBUG demo driver.
    private(set) var pointerInside = false

    /// Whether the mouse is down on the island.
    private(set) var pressed = false

    /// Current scale target of the whole island (hover grows it, press shrinks it). The
    /// view applies it through `IslandScaleEffect`; it is always set inside `withAnimation`
    /// so the spring for the role that caused it drives the change.
    private(set) var islandScale: CGFloat = 1

    /// 0...1 strength of the soft hover shadow: on under the pointer on a non-collapsed
    /// island, off otherwise. Faded over a fixed 300 ms, not by a role spring.
    private(set) var shadowStrength: Double = 0

    /// The activity music wants as the rest state (set by `NowPlayingActivityCoordinator`).
    private(set) var baseRestingActivity: ActivityID?

    /// An AI answer is on its way (thinking or streaming) and owns the island.
    private(set) var aiActive = false

    /// Counts finished-answer peeks, so each one gets its own id (and restarts the timer).
    @ObservationIgnored private var aiPeekToken = 0

    /// The activity the island returns to instead of collapsing: an answer in flight while
    /// there is one, else music while a track is loaded. The state machine treats it as the
    /// rest state, so it never auto-dismisses and every close lands on it.
    var restingActivity: ActivityID? {
        ActivityPriority.resting(ai: aiActive, base: baseRestingActivity)
    }

    #if DEBUG
    /// DEBUG `--demo-hold`: keep a transient on screen instead of letting its timer end it.
    @ObservationIgnored var suspendAutoDismiss = false
    #endif

    /// Fired after `state` actually changes (the panel manages its click-away
    /// monitor here).
    @ObservationIgnored var onStateChange: ((NotchState) -> Void)?

    /// Fired after geometry/screen updates (the panel re-applies its envelope).
    @ObservationIgnored var onGeometryChange: (() -> Void)?

    /// Reduce Motion lookup; injectable so tests do not depend on the system setting.
    @ObservationIgnored var reduceMotionProvider: () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// The animation of the latest state change and when it started: content-height
    /// updates that land while it is still settling reuse it, so the layout pass that
    /// reports the real height retargets the same spring instead of replacing it.
    @ObservationIgnored private var lastTransition: (animation: Animation, started: TimeInterval)?

    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    @ObservationIgnored private let durations: TransientDurations

    init(durations: TransientDurations = .standard) {
        self.durations = durations
    }

    // MARK: - Derived

    var isExpanded: Bool { state == .expanded }

    var pinned: Bool { !pinReasons.isEmpty }

    /// Whether the island is showing its resting activity (no timer applies).
    private var isAtRest: Bool {
        if case .activity(let id) = state { return id == restingActivity }
        return false
    }

    /// Default peek time, for callers that schedule around it (the DEBUG demo).
    var peekDuration: TimeInterval { durations.peek }

    var layout: NotchLayout? {
        geometry.map { NotchLayout(geometry: $0, screenFrame: screenFrame) }
    }

    /// Notch width (user override, else sampled).
    var collapsedNotchWidth: CGFloat {
        layout?.notchWidth(override: notchWidthOverride) ?? NotchGeometry.fallbackWidth
    }

    /// Notch / menu-bar height.
    var collapsedNotchHeight: CGFloat {
        geometry?.notchHeight ?? NotchGeometry.fallbackHeight
    }

    /// Width of each interactive status flank beside the notch when collapsed.
    var sideWidth: CGFloat {
        (layout?.metrics ?? .standard).sideWidth
    }

    /// How far the time and battery flanks sit outward in `state` (`nil`: hidden). Music
    /// and answer islands widen the notch, so the flanks move out by the wing width.
    func flankShift(for state: NotchState) -> CGFloat? {
        guard let layout else { return state == .collapsed ? 0 : nil }
        return layout.flankShift(for: state, override: notchWidthOverride, peekTextWidth: peekTextWidth)
    }

    /// Island size for a state, using the measured expanded content height.
    func islandSize(for state: NotchState) -> CGSize {
        guard let layout else {
            return CGSize(width: NotchGeometry.fallbackWidth, height: NotchGeometry.fallbackHeight)
        }
        return layout.islandSize(
            for: state,
            override: notchWidthOverride,
            contentHeight: expandedContentHeight,
            peekTextWidth: peekTextWidth
        )
    }

    /// Island geometry (size plus radii) for a state, from the runtime notch layout.
    func islandGeometry(for state: NotchState) -> IslandGeometry {
        guard let layout else {
            return .make(for: state, size: islandSize(for: state))
        }
        return layout.islandGeometry(
            for: state,
            override: notchWidthOverride,
            contentHeight: expandedContentHeight,
            peekTextWidth: peekTextWidth
        )
    }

    // MARK: - Inputs

    /// Feed one event through the state machine, applying its transition and
    /// managing the auto-dismiss timer it schedules (or cancels).
    func handle(_ event: NotchEvent) {
        let transition = NotchStateMachine.transition(
            from: state, on: event, pinned: pinned, durations: durations, resting: restingActivity
        )
        let changed = transition.next != state
        if changed {
            // One transaction carries the state, the island geometry derived from it and
            // the scale target, so a single role spring drives all of it and a retarget
            // mid-flight keeps the velocity.
            let role = NotchMotion.role(from: state, to: transition.next)
            let animation = NotchMotion.animation(for: role, reduceMotion: reduceMotionProvider())
            lastTransition = (animation, MotionClock.uptime())
            withAnimation(animation) {
                state = transition.next
                if state == .collapsed {
                    pointerInside = false
                    pressed = false
                    shadowStrength = 0
                }
                islandScale = NotchMotion.islandScale(for: state, pointerInside: pointerInside, pressed: pressed)
            }
        }

        switch transition.next {
        case .peek, .hud, .activity:
            if let after = transition.autoDismissAfter, let kind = transientKind(of: transition.next) {
                scheduleAutoDismiss(kind: kind, after: after)
            } else if isAtRest {
                cancelAutoDismiss() // a peek timer must not outlive the peek it belonged to
            }
        case .collapsed, .expanded:
            cancelAutoDismiss()
        }

        // A stale `timeout` the state machine ignores can orphan the dismiss clock:
        // the completing task nils `dismissTask` before calling `handle`, and an
        // ignored post leaves `autoDismissAfter` nil so nothing reschedules.
        if case .timeout(let firedKind) = event,
           let currentKind = transientKind(of: state),
           firedKind != currentKind,
           !isAtRest,
           !hasPendingAutoDismiss {
            scheduleAutoDismiss(kind: currentKind, after: duration(for: currentKind))
        }

        if changed { onStateChange?(state) }
    }

    func update(geometry: NotchGeometry, screenFrame: CGRect) {
        self.geometry = geometry
        self.screenFrame = screenFrame
        onGeometryChange?()
    }

    /// The expanded content reported a new measured height. Ignored unless the island is
    /// expanded (a closing view measures garbage). Applied on the spring that is still
    /// settling the state change, else on `widen`.
    func updateExpandedContentHeight(_ height: CGFloat) {
        guard state == .expanded, height.isFinite, height >= 0,
              abs(height - expandedContentHeight) > 0.01 else { return }
        let settling = lastTransition.flatMap { last -> Animation? in
            MotionClock.uptime() - last.started < Self.settlingWindow ? last.animation : nil
        }
        let animation = settling
            ?? NotchMotion.animation(for: .widen, reduceMotion: reduceMotionProvider())
        withAnimation(animation) { expandedContentHeight = height }
    }

    /// How long after a state change a content-height update still counts as part of it.
    private static let settlingWindow: TimeInterval = 0.6

    /// Pointer entered or left the island: spring the scale (the view fades the shadow).
    func setPointerInside(_ inside: Bool) {
        guard inside != pointerInside else { return }
        pointerInside = inside
        if !inside { pressed = false }
        updateScale(role: inside ? .hoverIn : .hoverOut)
        let shadow: Double = inside && state != .collapsed ? 1 : 0
        if shadow != shadowStrength {
            withAnimation(NotchMotion.shadowFade) { shadowStrength = shadow }
        }
    }

    /// Mouse went down or up on the island.
    func setPressed(_ down: Bool) {
        guard down != pressed else { return }
        pressed = down
        updateScale(role: .press)
    }

    private func updateScale(role: MotionRole) {
        let target = NotchMotion.islandScale(for: state, pointerInside: pointerInside, pressed: pressed)
        guard target != islandScale else { return }
        withAnimation(NotchMotion.animation(for: role, reduceMotion: reduceMotionProvider())) {
            islandScale = target
        }
    }

    /// Set or clear the resting activity. Does not move the island: post the activity (or
    /// dismiss it) through `handle(_:)` after changing it.
    func setRestingActivity(_ id: ActivityID?) {
        baseRestingActivity = id
    }

    /// An AI answer started or stopped. Does not move the island: `applyAI` does.
    func setAIActive(_ active: Bool) {
        aiActive = active
    }

    /// Apply one effect of the answer's lifecycle. `answerLine` is the first line of the
    /// finished answer, used to size the peek before it appears.
    func applyAI(_ effect: AIActivityEffect, answerLine: String = "") {
        switch effect {
        case .activate:
            setAIActive(true)
            handle(.activityPosted(.ai))
        case .complete:
            peekTextWidth = PeekTextMeasure.width(title: answerLine, artist: AIActivityLogic.peekCaption)
            aiPeekToken += 1
            // Posted while the answer still rests the island, so the peek may play over it.
            handle(.peekPosted(.aiAnswer(token: aiPeekToken)))
            setAIActive(false)
        case .deactivate:
            setAIActive(false)
            handle(.activityDismissed(.ai))
        }
    }

    func setPin(_ reason: PinReason, _ active: Bool) {
        if active {
            pinReasons.insert(reason)
        } else {
            pinReasons.remove(reason)
        }
    }

    // MARK: - Hit testing

    /// Regions of the panel (in its bottom-left-origin view coordinates) that
    /// should receive mouse events for the CURRENT state. Everything else in the
    /// pre-sized envelope must fall through to windows below — the envelope
    /// spans well past the visible island (docs/PARITY-ROADMAP.md §2.7 risk).
    func interactiveRects() -> [CGRect] {
        guard let layout else { return [] }
        let panel = layout.panelFrame(override: notchWidthOverride)

        func topCentered(_ size: CGSize) -> CGRect {
            CGRect(
                x: ((panel.width - size.width) / 2).rounded(),
                y: panel.height - size.height,
                width: size.width,
                height: size.height
            )
        }

        switch state {
        case .collapsed:
            // The whole strip (flank + notch + flank); SwiftUI contentShape
            // narrows hits to the actual controls so empty flank areas stay
            // click-through within it.
            let strip = CGSize(
                width: layout.collapsedStripWidth(override: notchWidthOverride),
                height: layout.geometry.notchHeight
            )
            return [topCentered(strip)]
        case .hud, .expanded:
            return [topCentered(islandSize(for: state))]
        case .peek, .activity:
            // The island plus, when the flanks stay visible beside it, their strip.
            var rects = [topCentered(islandSize(for: state))]
            if let shift = flankShift(for: state) {
                rects.append(topCentered(CGSize(
                    width: layout.flankStripWidth(shift: shift, override: notchWidthOverride),
                    height: layout.geometry.notchHeight
                )))
            }
            return rects
        }
    }

    // MARK: - Auto-dismiss clock

    /// Whether a transient auto-dismiss is currently scheduled (test hook).
    var hasPendingAutoDismiss: Bool {
        guard let dismissTask else { return false }
        return !dismissTask.isCancelled
    }

    private func transientKind(of state: NotchState) -> TransientKind? {
        switch state {
        case .peek: return .peek
        case .hud: return .hud
        case .activity: return .activity
        case .collapsed, .expanded: return nil
        }
    }

    private func duration(for kind: TransientKind) -> TimeInterval {
        switch kind {
        case .peek: return durations.peek
        case .hud: return durations.hud
        case .activity: return durations.activity
        }
    }

    private func scheduleAutoDismiss(kind: TransientKind, after seconds: TimeInterval) {
        dismissTask?.cancel()
        dismissTask = nil
        #if DEBUG
        if suspendAutoDismiss { return }
        #endif
        dismissTask = Task { [weak self] in
            await MotionClock.sleep(seconds)
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.dismissTask = nil
            self.handle(.timeout(kind))
        }
    }

    private func cancelAutoDismiss() {
        dismissTask?.cancel()
        dismissTask = nil
    }
}
