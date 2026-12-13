import SwiftUI

/// The island's outline, drawn inside the fixed panel bounds: top-anchored and
/// horizontally centred, whatever the rect it is given. Corners are continuous
/// (squircle-like): each is three cubic Béziers whose curvature ramps up and down
/// instead of jumping, the way a quarter-circle `addArc` corner does.
///
/// Replaces `NotchIslandShape`. Animates one `IslandGeometry`, so width, height, all
/// four radii and the shoulder interpolate together.
struct IslandShape: Shape {
    var geometry: IslandGeometry
    /// Only the fill pass logs to `MotionLog`; clip and stroke passes redraw the same frame.
    var logsFrames = false

    var animatableData: IslandGeometry {
        get { geometry }
        set { geometry = newValue }
    }

    /// Corner smoothing: 0 is a circular arc, higher values reach further along the edges.
    /// 0.6 matches the squircle iOS draws.
    static let smoothing: CGFloat = 0.6

    func path(in rect: CGRect) -> Path {
        let drawn = Self.drawnGeometry(geometry, in: rect)
        #if DEBUG
        if logsFrames, MotionLog.isEnabled {
            MotionLog.sample("shape", [
                Double(drawn.width), Double(drawn.height),
                Double(drawn.topLeft), Double(drawn.topRight),
                Double(drawn.bottomLeft), Double(drawn.bottomRight),
                Double(drawn.shoulder)
            ])
        }
        #endif
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0,
              drawn.width > 0, drawn.height > 0 else { return Path() }
        return Self.outline(for: drawn, in: rect)
    }

    /// The geometry as it will be drawn: sanitised, radii clamped, and the body plus its
    /// shoulder flare forced inside `rect`.
    static func drawnGeometry(_ geometry: IslandGeometry, in rect: CGRect) -> IslandGeometry {
        var fitted = geometry.normalized
        let boundsWidth = rect.width.isFinite ? max(0, rect.width) : 0
        let boundsHeight = rect.height.isFinite ? max(0, rect.height) : 0
        fitted.width = min(fitted.width, boundsWidth)
        fitted.height = min(fitted.height, boundsHeight)
        // The flare sits outside the body on both sides, so it must fit in the leftover width.
        fitted.shoulder = min(fitted.shoulder, max(0, (boundsWidth - fitted.width) / 2))
        return fitted.normalized
    }

    // MARK: - Path

    private static func outline(for geo: IslandGeometry, in rect: CGRect) -> Path {
        let left = rect.midX - geo.width / 2
        let right = left + geo.width
        let top = rect.minY
        let bottom = top + geo.height
        let flare = geo.shoulder > 0.01 ? geo.shoulder : 0

        let reach = min(geo.width, geo.height) / 2
        func extent(_ radius: CGFloat) -> CGFloat { min((1 + smoothing) * radius, reach) }
        let topLeftExtent = flare > 0 ? flare : extent(geo.topLeft)
        let topRightExtent = flare > 0 ? flare : extent(geo.topRight)
        let bottomLeftExtent = extent(geo.bottomLeft)
        let bottomRightExtent = extent(geo.bottomRight)

        var path = Path()
        if flare > 0 {
            path.move(to: CGPoint(x: left - flare, y: top))
            path.addLine(to: CGPoint(x: right + flare, y: top))
        } else {
            path.move(to: CGPoint(x: left + topLeftExtent, y: top))
            path.addLine(to: CGPoint(x: right - topRightExtent, y: top))
        }
        // Top right. With a shoulder the corner is the concave flare, so the incoming
        // edge runs the other way and the corner point sits on the body edge.
        addCorner(&path, at: CGPoint(x: right, y: top),
                  incoming: flare > 0 ? CGVector(dx: -1, dy: 0) : CGVector(dx: 1, dy: 0),
                  outgoing: CGVector(dx: 0, dy: 1), extent: topRightExtent)
        path.addLine(to: CGPoint(x: right, y: bottom - bottomRightExtent))
        addCorner(&path, at: CGPoint(x: right, y: bottom),
                  incoming: CGVector(dx: 0, dy: 1), outgoing: CGVector(dx: -1, dy: 0),
                  extent: bottomRightExtent)
        path.addLine(to: CGPoint(x: left + bottomLeftExtent, y: bottom))
        addCorner(&path, at: CGPoint(x: left, y: bottom),
                  incoming: CGVector(dx: -1, dy: 0), outgoing: CGVector(dx: 0, dy: -1),
                  extent: bottomLeftExtent)
        path.addLine(to: CGPoint(x: left, y: top + topLeftExtent))
        addCorner(&path, at: CGPoint(x: left, y: top),
                  incoming: CGVector(dx: 0, dy: -1),
                  outgoing: flare > 0 ? CGVector(dx: -1, dy: 0) : CGVector(dx: 1, dy: 0),
                  extent: topLeftExtent)
        path.closeSubpath()
        return path
    }

    /// One continuous corner. `corner` is where the two straight edges would meet,
    /// `incoming` the unit direction of travel into it, `outgoing` the unit direction
    /// out of it. The curve starts `extent` before `corner` and ends `extent` after it.
    ///
    /// Geometry follows the usual squircle construction: a lead-in cubic whose handle
    /// grows from zero curvature, a short circular section (itself a cubic) and the
    /// mirror lead-out, so curvature is continuous where the pieces join.
    private static func addCorner(
        _ path: inout Path,
        at corner: CGPoint,
        incoming along: CGVector,
        outgoing across: CGVector,
        extent: CGFloat
    ) {
        guard extent > 0.01 else {
            path.addLine(to: corner)
            return
        }
        let xi = smoothing
        let radius = extent / (1 + xi)
        let arcMeasure = (Double.pi / 2) * (1 - Double(xi))
        let chord = CGFloat(sin(arcMeasure / 2)) * radius * CGFloat(2.0.squareRoot())
        let alpha = (Double.pi / 2 - arcMeasure) / 2
        let beta = (Double.pi / 4) * Double(xi)
        let lead = radius * CGFloat(tan(alpha / 2))
        let tail = lead * CGFloat(cos(beta))
        let rise = tail * CGFloat(tan(beta))
        let blend = (extent - chord - tail - rise) / 3
        let ramp = 2 * blend

        let start = CGPoint(x: corner.x - along.dx * extent, y: corner.y - along.dy * extent)
        func point(from origin: CGPoint, _ forward: CGFloat, _ sideways: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + along.dx * forward + across.dx * sideways,
                    y: origin.y + along.dy * forward + across.dy * sideways)
        }

        path.addLine(to: start)
        let p3 = point(from: start, ramp + blend + tail, rise)
        path.addCurve(to: p3, control1: point(from: start, ramp, 0), control2: point(from: start, ramp + blend, 0))

        let handle = 4.0 / 3.0 * CGFloat(tan(arcMeasure / 4)) * radius
        let p4 = point(from: p3, chord, chord)
        let sinB = CGFloat(sin(beta))
        let cosB = CGFloat(cos(beta))
        path.addCurve(
            to: p4,
            control1: point(from: p3, handle * cosB, handle * sinB),
            control2: point(from: p4, -handle * sinB, -handle * cosB)
        )

        path.addCurve(
            to: point(from: p4, rise, ramp + blend + tail),
            control1: point(from: p4, rise, tail),
            control2: point(from: p4, rise, blend + tail)
        )
    }
}

/// The island's black body: fill, a soft hover shadow and a hairline that fades in from
/// transparent at the top to about 10 % white at the bottom, on the expanded island only.
/// The fill is fully opaque whenever it is drawn: `fillVisible` is a switch the caller flips
/// outside any animation, never a fade (a fading fill reads as a grey, see-through box).
struct IslandShell: View {
    let geometry: IslandGeometry
    /// `false` hides the fill (collapsed island blended into the menu bar on a notchless display).
    let fillVisible: Bool
    /// 1 on the expanded island, 0 otherwise.
    let strokeOpacity: Double
    /// 0...1 hover shadow strength.
    let shadowOpacity: Double

    var body: some View {
        GeometryReader { proxy in
            // The gradient spans the island, not the whole (much taller) panel.
            let endY = proxy.size.height > 0 ? min(1, geometry.height / proxy.size.height) : 1
            ZStack {
                IslandShape(geometry: geometry, logsFrames: true)
                    .fill(Color.black.opacity(fillVisible ? 1 : 0))
                    .shadow(color: NotchPalette.shadow(strength: shadowOpacity), radius: 14, x: 0, y: 6)
                IslandShape(geometry: geometry)
                    .stroke(
                        LinearGradient(
                            colors: NotchPalette.islandStroke,
                            startPoint: .top,
                            endPoint: UnitPoint(x: 0.5, y: endY)
                        ),
                        lineWidth: 1
                    )
                    .opacity(strokeOpacity)
            }
        }
        .allowsHitTesting(false)
    }
}

/// When the island's black fill is drawn. On a notched Mac the collapsed island is the
/// hardware notch rect, so black behind the camera housing is invisible and always drawn.
/// A notchless display shows nothing while collapsed (unless the user turned blending
/// off) and the fill appears, fully opaque, as soon as the island opens.
enum IslandFill {
    static func isVisible(state: NotchState, hasNotch: Bool, blendCollapsed: Bool) -> Bool {
        state != .collapsed || hasNotch || !blendCollapsed
    }

    /// How long a closing island keeps its fill on a notchless display, so the shape
    /// finishes shrinking before it disappears.
    static let hideDelay: TimeInterval = 0.6
}
