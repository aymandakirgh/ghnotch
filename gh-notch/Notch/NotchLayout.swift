import CoreGraphics
import Foundation

/// Pure layout math for the morphing panel (docs/PARITY-ROADMAP.md §2.2–2.3).
///
/// Two coordinate spaces:
/// - `panelFrame(...)` is in AppKit screen coordinates (origin bottom-left): the
///   ONE pre-sized window envelope. The panel window is set to this frame once
///   per screen change and never resized on expand/collapse — the morph happens
///   entirely in SwiftUI inside it.
/// - `islandSize(...)` is a plain size: the visible black island the SwiftUI
///   layer draws top-center inside the panel, per state. Springs animate between
///   these sizes.
///
/// Replaces `NotchViewModel.currentFrame`'s fixed `expandedSize = 380×410`:
/// expanded height is now measured content, capped at a fraction of the screen.
struct NotchLayout: Equatable {

    struct Metrics: Equatable {
        /// Width of each interactive status flank beside the notch (collapsed).
        var sideWidth: CGFloat = 124
        /// Minimum width of the expanded surface (grows to fit wide notches).
        var expandedWidth: CGFloat = 380
        /// Expanded content height cap, as a fraction of the screen height.
        var expandedHeightFraction: CGFloat = 0.6
        /// Extra island width on EACH side of the notch for peek/hud/activity.
        var transientWingWidth: CGFloat = 88
        /// Wing width of an activity island: room for a small tile on one side and a
        /// glyph on the other, no more.
        var activityWingWidth: CGFloat = 56
        /// Wing width of a peek: art on one side, a two-line title on the other.
        var peekWingWidth: CGFloat = 108
        /// Track-change peek: a content row below the notch band, height of that row: `s` above the
        /// art tile, the tile, `islandInset` below it.
        var peekRowHeight: CGFloat = NotchSpacing.s + 28 + NotchSpacing.islandInset
        /// Narrowest peek island: the notch plus this much on each side.
        var peekMinWing: CGFloat = 24
        /// Widest peek island; long titles scroll as a marquee instead of growing it.
        var peekMaxWidth: CGFloat = 300
        /// Horizontal inset of the peek row's content.
        var peekInset: CGFloat = NotchSpacing.islandInset
        /// Side of the art tile in the peek row.
        var peekArtSize: CGFloat = 28
        /// Space between the art tile and the title column.
        var peekArtGap: CGFloat = NotchSpacing.inline
        /// How far a transient island dips below the notch bottom edge.
        var transientExtraHeight: CGFloat = 8

        static let standard = Metrics()
    }

    let geometry: NotchGeometry
    /// Frame of the screen hosting this panel (AppKit coordinates).
    let screenFrame: CGRect
    let metrics: Metrics

    init(geometry: NotchGeometry, screenFrame: CGRect, metrics: Metrics = .standard) {
        self.geometry = geometry
        self.screenFrame = screenFrame
        self.metrics = metrics
    }

    /// Notch width honoring the user override (Settings), else the sampled one.
    func notchWidth(override: CGFloat? = nil) -> CGFloat {
        if let override, override > 0 { return override }
        return geometry.collapsedFrame.width
    }

    /// Upper bound for the expanded surface's content height.
    var maxExpandedContentHeight: CGFloat {
        (screenFrame.height * metrics.expandedHeightFraction).rounded(.down)
    }

    /// The collapsed interactive strip's width (flank + notch + flank). The
    /// island itself is only the notch part; the flanks carry time/battery and
    /// stay click-through where empty.
    func collapsedStripWidth(override: CGFloat? = nil) -> CGFloat {
        notchWidth(override: override) + 2 * metrics.sideWidth
    }

    /// How far the time and battery flanks sit outward from their collapsed place, so they
    /// stay clear of the island's wings while music (or an answer) is the resting state.
    /// `0` collapsed, the wing width on every small island (activity, peek, hud: time and
    /// battery stay readable beside them), `nil` where the flanks are hidden (expanded).
    func flankShift(
        for state: NotchState,
        override: CGFloat? = nil,
        peekTextWidth: CGFloat = 0
    ) -> CGFloat? {
        switch state {
        case .collapsed:
            return 0
        case .activity, .peek, .hud:
            return wingExtent(for: state, override: override, peekTextWidth: peekTextWidth)
        case .expanded:
            return nil
        }
    }

    /// The widest shift any state can ask for, so the one pre-sized panel always has room.
    func widestFlankShift(override: CGFloat? = nil) -> CGFloat {
        let peekWidth = min(metrics.peekMaxWidth, expandedPanelWidth(override: override))
        let peek = (peekWidth - notchWidth(override: override)) / 2
        return max(metrics.activityWingWidth, metrics.peekWingWidth, metrics.transientWingWidth, peek, 0)
    }

    /// Width of the flank strip (flank + notch + flank) once each flank moved out by `shift`.
    func flankStripWidth(shift: CGFloat, override: CGFloat? = nil) -> CGFloat {
        collapsedStripWidth(override: override) + 2 * max(0, shift)
    }

    private func wingExtent(for state: NotchState, override: CGFloat?, peekTextWidth: CGFloat) -> CGFloat {
        let island = islandSize(for: state, override: override, peekTextWidth: peekTextWidth).width
        return max(0, ((island - notchWidth(override: override)) / 2).rounded(.up))
    }

    private func expandedPanelWidth(override: CGFloat?) -> CGFloat {
        max(metrics.expandedWidth, notchWidth(override: override))
    }

    /// The one pre-sized window envelope, in screen coordinates. Wide enough for
    /// the widest flank strip AND the expanded surface; tall enough for the notch
    /// plus the expanded content cap. Anchored to the top of the screen,
    /// horizontally centered on the notch.
    func panelFrame(override: CGFloat? = nil) -> CGRect {
        let notch = geometry.collapsedFrame
        let width = max(flankStripWidth(shift: widestFlankShift(override: override), override: override),
                        expandedPanelWidth(override: override))
        let height = geometry.notchHeight + maxExpandedContentHeight
        return CGRect(
            x: notch.midX - width / 2,
            y: notch.maxY - height,
            width: width,
            height: height
        )
    }

    /// Size of the drawn island for a state. `contentHeight` is the measured
    /// expanded content height (ignored for other states).
    func islandSize(
        for state: NotchState,
        override: CGFloat? = nil,
        contentHeight: CGFloat = 0,
        peekTextWidth: CGFloat = 0
    ) -> CGSize {
        let notchWidth = notchWidth(override: override)
        let panelWidth = panelFrame(override: override).width

        switch state {
        case .collapsed:
            return CGSize(width: notchWidth, height: geometry.notchHeight)
        case .peek(let content) where content.usesRowLayout:
            return nowPlayingPeekSize(textWidth: peekTextWidth, override: override)
        case .peek, .hud, .activity:
            let width = min(notchWidth + 2 * wingWidth(for: state), panelWidth)
            return CGSize(width: width,
                          height: geometry.notchHeight + metrics.transientExtraHeight)
        case .expanded:
            let width = min(max(metrics.expandedWidth, notchWidth), panelWidth)
            let clamped = min(sanitizedContentHeight(contentHeight), maxExpandedContentHeight)
            return CGSize(width: width, height: geometry.notchHeight + clamped)
        }
    }

    /// The track-change peek: the notch band on top and a row below it (art tile, then a
    /// title over artist column). Width hugs that row, never narrower than the notch plus
    /// `peekMinWing` on each side, never wider than `peekMaxWidth` or the panel, and always
    /// centred on the notch. `textWidth` is the natural width of the longer text line.
    func nowPlayingPeekSize(textWidth: CGFloat, override: CGFloat? = nil) -> CGSize {
        let notchWidth = notchWidth(override: override)
        let panelWidth = panelFrame(override: override).width
        let text = textWidth.isFinite ? max(0, textWidth) : 0
        let content = 2 * metrics.peekInset + metrics.peekArtSize + metrics.peekArtGap + text
        let lowest = min(notchWidth + 2 * metrics.peekMinWing, panelWidth)
        let highest = max(lowest, min(metrics.peekMaxWidth, panelWidth))
        return CGSize(width: min(max(content, lowest), highest),
                      height: geometry.notchHeight + metrics.peekRowHeight)
    }

    /// Width of each wing of a transient island.
    func wingWidth(for state: NotchState) -> CGFloat {
        switch state {
        case .activity: return metrics.activityWingWidth
        case .peek: return metrics.peekWingWidth
        case .hud, .collapsed, .expanded: return metrics.transientWingWidth
        }
    }

    /// GeometryChange can briefly report non-finite values during layout churn.
    /// NaN (undefined) collapses to zero so the island never becomes NaN-sized;
    /// `+∞` (overflow) is left as-is so the caller's `min(_, maxExpandedContent…)`
    /// clamps it to the cap exactly like any absurdly large finite height —
    /// never to zero. `-∞` and negatives floor at zero.
    private func sanitizedContentHeight(_ contentHeight: CGFloat) -> CGFloat {
        guard !contentHeight.isNaN else { return 0 }
        return max(contentHeight, 0)
    }
}
