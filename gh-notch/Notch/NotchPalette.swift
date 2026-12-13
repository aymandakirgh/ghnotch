import SwiftUI

/// The one set of semantic colours for everything drawn on the island, which is always
/// pure black. Text steps down through three white levels; surfaces and lines are fainter
/// whites. No view carries its own `.opacity` literal for a colour: it names a token here.
enum NotchPalette {

    /// White alpha per token, as plain numbers so the contrast contract is unit-testable
    /// (the pixel gate in `tools/visual-check.py` asserts the same bounds on rendered text).
    enum Level {
        static let textPrimary = 0.92
        static let textSecondary = 0.58
        static let textTertiary = 0.38
        /// Divider between sections.
        static let hairline = 0.08
        /// Resting fill of a field or control well.
        static let fillControl = 0.08
        /// Resting fill of a chip or a tile.
        static let fillSubtle = 0.06
        /// Empty artwork tile.
        static let tileFill = 0.10
        /// Scrubber track.
        static let track = 0.16
        /// One-point outline of a tile or of the island.
        static let border = 0.10
        /// Dashed drop zone outline.
        static let dashedBorder = 0.15
        /// Colour glow behind the expanded cover art (an opacity, not a white level).
        static let glow = 0.55
        /// Hover shadow at full strength (black).
        static let shadow = 0.38
        /// Resting tint of the thinking border, under the moving highlight.
        static let accentTrace = 0.30
        /// Peak of the moving highlight.
        static let accentSweep = 0.95
        /// Orb glow range (dim ... bright).
        static let orbGlowMin = 0.35
        static let orbGlowMax = 0.90
    }

    /// The cool accent of the AI surfaces (thinking border, island orb, answer peek).
    enum Accent {
        static let hue = 0.56
        static let saturation = 0.55
        static let brightness = 1.0
        /// The orb's whiter core.
        static let coreSaturation = 0.15
    }

    private static func white(_ alpha: Double) -> Color { Color(white: 1, opacity: alpha) }

    /// Titles, clock digits, the one thing to read first.
    static let textPrimary = white(Level.textPrimary)
    /// Artists, dates, section labels.
    static let textSecondary = white(Level.textSecondary)
    /// Hints, units, placeholders.
    static let textTertiary = white(Level.textTertiary)

    static let hairline = white(Level.hairline)
    static let fillControl = white(Level.fillControl)
    static let fillSubtle = white(Level.fillSubtle)
    static let tileFill = white(Level.tileFill)
    static let track = white(Level.track)
    static let border = white(Level.border)
    static let dashedBorder = white(Level.dashedBorder)
    static let glow = Level.glow

    /// The cool accent at an alpha.
    static func accent(_ alpha: Double = 1) -> Color {
        Color(hue: Accent.hue, saturation: Accent.saturation, brightness: Accent.brightness, opacity: alpha)
    }
    /// The orb's bright centre.
    static let accentCore = Color(hue: Accent.hue, saturation: Accent.coreSaturation, brightness: 1)

    /// The island's hover shadow for a 0...1 strength.
    static func shadow(strength: Double) -> Color {
        Color(white: 0, opacity: Level.shadow * strength)
    }

    /// The island outline: transparent at the top, `border` at the bottom.
    static var islandStroke: [Color] { [white(0), border] }
}
