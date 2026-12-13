import SwiftUI

/// The island's drawn geometry: body size, four corner radii and the concave
/// "shoulder" where the island meets the screen top. One value, one spring: it is a
/// `VectorArithmetic`, so a single animation drives the size and every radius on the
/// same clock (the old shape animated only a bottom radius beside a separate frame).
///
/// The initializer sanitises (non-finite and negative become 0) and clamps each radius
/// to `min(width, height) / 2`. The arithmetic operators do NOT clamp, so interpolation
/// stays linear; `IslandShape` re-normalises at draw time because a spring that
/// overshoots can briefly produce a negative radius or width.
struct IslandGeometry: Equatable {
    var width: CGFloat
    var height: CGFloat
    var topLeft: CGFloat
    var topRight: CGFloat
    var bottomLeft: CGFloat
    var bottomRight: CGFloat
    /// Concave fillet radius flaring outward from the body's top corners (0 collapsed).
    /// Replaces the convex top corners while it is non-zero.
    var shoulder: CGFloat

    init(
        width: CGFloat,
        height: CGFloat,
        topLeft: CGFloat = 0,
        topRight: CGFloat = 0,
        bottomLeft: CGFloat = 0,
        bottomRight: CGFloat = 0,
        shoulder: CGFloat = 0
    ) {
        let safeWidth = Self.sanitize(width)
        let safeHeight = Self.sanitize(height)
        let limit = min(safeWidth, safeHeight) / 2
        self.width = safeWidth
        self.height = safeHeight
        self.topLeft = min(Self.sanitize(topLeft), limit)
        self.topRight = min(Self.sanitize(topRight), limit)
        self.bottomLeft = min(Self.sanitize(bottomLeft), limit)
        self.bottomRight = min(Self.sanitize(bottomRight), limit)
        self.shoulder = min(Self.sanitize(shoulder), limit)
    }

    /// Unclamped memberwise construction for the arithmetic below.
    private init(raw values: [CGFloat]) {
        width = values[0]
        height = values[1]
        topLeft = values[2]
        topRight = values[3]
        bottomLeft = values[4]
        bottomRight = values[5]
        shoulder = values[6]
    }

    private var values: [CGFloat] {
        [width, height, topLeft, topRight, bottomLeft, bottomRight, shoulder]
    }

    /// The same geometry passed back through the sanitising, clamping initializer.
    var normalized: IslandGeometry {
        IslandGeometry(
            width: width, height: height,
            topLeft: topLeft, topRight: topRight,
            bottomLeft: bottomLeft, bottomRight: bottomRight,
            shoulder: shoulder
        )
    }

    private static func sanitize(_ value: CGFloat) -> CGFloat {
        value.isFinite ? max(0, value) : 0
    }
}

// MARK: - Animation arithmetic

extension IslandGeometry: VectorArithmetic {
    static let zero = IslandGeometry(raw: [0, 0, 0, 0, 0, 0, 0])

    static func + (lhs: IslandGeometry, rhs: IslandGeometry) -> IslandGeometry {
        IslandGeometry(raw: zip(lhs.values, rhs.values).map { $0 + $1 })
    }

    static func - (lhs: IslandGeometry, rhs: IslandGeometry) -> IslandGeometry {
        IslandGeometry(raw: zip(lhs.values, rhs.values).map { $0 - $1 })
    }

    mutating func scale(by rhs: Double) {
        self = IslandGeometry(raw: values.map { $0 * CGFloat(rhs) })
    }

    var magnitudeSquared: Double {
        values.reduce(0) { $0 + Double($1 * $1) }
    }
}

// MARK: - Per state

extension IslandGeometry {

    /// Corner and shoulder radii per state, independent of size.
    struct Style: Equatable {
        let topLeft: CGFloat
        let topRight: CGFloat
        let bottomLeft: CGFloat
        let bottomRight: CGFloat
        let shoulder: CGFloat

        static let collapsed = Style(topLeft: 0, topRight: 0, bottomLeft: 10, bottomRight: 10, shoulder: 0)
        /// 18 pt is concentric with a 28 pt tile inset 12 pt from the island bottom (D5).
        static let transient = Style(topLeft: 0, topRight: 0, bottomLeft: 18, bottomRight: 18, shoulder: 6)
        static let expanded = Style(topLeft: 0, topRight: 0, bottomLeft: 22, bottomRight: 22, shoulder: 10)

        static func of(_ state: NotchState) -> Style {
            switch state {
            case .collapsed: return .collapsed
            case .peek, .hud, .activity: return .transient
            case .expanded: return .expanded
            }
        }
    }

    /// Geometry for a state at a given body size. The size comes from
    /// `NotchLayout.islandSize` (runtime notch geometry), never from a pixel literal.
    static func make(for state: NotchState, size: CGSize) -> IslandGeometry {
        let style = Style.of(state)
        return IslandGeometry(
            width: size.width,
            height: size.height,
            topLeft: style.topLeft,
            topRight: style.topRight,
            bottomLeft: style.bottomLeft,
            bottomRight: style.bottomRight,
            shoulder: style.shoulder
        )
    }
}

extension NotchLayout {
    /// The drawn island geometry for a state: `islandSize` plus the per-state radii.
    func islandGeometry(
        for state: NotchState,
        override: CGFloat? = nil,
        contentHeight: CGFloat = 0,
        peekTextWidth: CGFloat = 0
    ) -> IslandGeometry {
        .make(for: state, size: islandSize(
            for: state, override: override, contentHeight: contentHeight, peekTextWidth: peekTextWidth
        ))
    }
}
