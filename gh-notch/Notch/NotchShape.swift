import SwiftUI

/// The drawn black island — the visible surface for every non-collapsed state
/// (collapsed keeps the v0.3 transparent "blends with the menu bar" look until
/// the `blendCollapsed` setting lands in slice E).
///
/// Top corners stay square so the surface hugs the notch/menu-bar edge; bottom
/// corners are continuous-rounded, radius per state. `NotchIslandShape` animates
/// its radius, so state changes spring both size and radii.
struct NotchIslandBackground: View {
    let state: NotchState

    var body: some View {
        let shape = NotchIslandShape(bottomRadius: Self.bottomRadius(for: state))
        shape
            .fill(.black)
            .overlay(shape.strokeBorder(.white.opacity(Self.strokeOpacity(for: state)), lineWidth: 1))
    }

    /// Bottom corner radius per state: subtle on the small transient island,
    /// the familiar 22pt on the full dropdown.
    static func bottomRadius(for state: NotchState) -> CGFloat {
        switch state {
        case .collapsed:
            return 10
        case .peek, .hud, .activity:
            return 14
        case .expanded:
            return 22
        }
    }

    /// The hairline border reads well on the big surface; keep transients
    /// subtler and the collapsed strip invisible.
    static func strokeOpacity(for state: NotchState) -> Double {
        switch state {
        case .collapsed:
            return 0
        case .peek, .hud, .activity:
            return 0.08
        case .expanded:
            return 0.12
        }
    }
}

/// Square top corners, continuous-rounded bottom corners. Draws exactly what the
/// `UnevenRoundedRectangle` it wraps would; it exists so the drawn rect and radii
/// can be sampled per frame (DEBUG `MotionLog`) and so the radius animates.
struct NotchIslandShape: InsettableShape {
    var bottomRadius: CGFloat
    private var insetAmount: CGFloat = 0

    init(bottomRadius: CGFloat) {
        self.bottomRadius = bottomRadius
    }

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        #if DEBUG
        // The inset (stroke) pass redraws the same frame; log the fill pass only.
        if MotionLog.isEnabled, insetAmount == 0 {
            MotionLog.sample("shape", [
                Double(rect.width), Double(rect.height), 0, Double(bottomRadius), Double(bottomRadius), 0
            ])
        }
        #endif
        let radius = max(0, bottomRadius - insetAmount)
        return UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: radius,
            bottomTrailingRadius: radius,
            topTrailingRadius: 0,
            style: .continuous
        ).path(in: rect.insetBy(dx: insetAmount, dy: insetAmount))
    }

    func inset(by amount: CGFloat) -> NotchIslandShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
}
