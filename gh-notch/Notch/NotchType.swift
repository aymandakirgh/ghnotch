import AppKit
import SwiftUI

/// The eight text roles of the island and the symbol sizes. Each role is one `Font` and the
/// `NSFont` with the same metrics, so the text-box trim, the layout probes and the peek
/// measurement use the numbers SwiftUI draws with. Tracking is 0 everywhere but the section
/// header; no role ever uses `minimumScaleFactor`.
enum NotchType {

    enum Role: CaseIterable {
        /// Expanded clock.
        case display
        /// Collapsed time, chip and battery percent: the system menu bar font.
        case menuBar
        /// Now Playing card title.
        case title
        /// Field input and the streamed answer.
        case body
        /// Card artist, calendar titles, empty states, local result, Thinking.
        case callout
        /// Section headers and the peek title.
        case label
        /// Date line, calendar time column, hint chips, shelf names.
        case caption
        /// The floor: scrubber times, calendar relative, source app, peek subtitle, shelf sizes.
        case micro

        var size: CGFloat {
            switch self {
            case .display: return 28
            case .menuBar: return NSFont.menuBarFont(ofSize: 0).pointSize
            case .title: return 14
            case .body: return 13
            case .callout: return 12
            case .label, .caption: return 11
            case .micro: return 10
            }
        }

        var weight: Font.Weight {
            switch self {
            case .display, .title, .label: return .semibold
            case .caption: return .medium
            case .menuBar, .body, .callout, .micro: return .regular
            }
        }

        var isRounded: Bool { self == .display }

        var hasMonospacedDigits: Bool {
            switch self {
            case .display, .menuBar, .caption, .micro: return true
            case .title, .body, .callout, .label: return false
            }
        }

        /// Line spacing added between the lines of a multi-line text (the answer).
        var lineSpacing: CGFloat { self == .body ? 3 : 0 }

        var font: Font {
            let base = Font.system(size: size, weight: weight, design: isRounded ? .rounded : .default)
            return hasMonospacedDigits ? base.monospacedDigit() : base
        }

        var probeFont: ProbeFont { ProbeFont(size: size, weight: weight, rounded: isRounded) }
        var nsFont: NSFont { probeFont.nsFont }

        var ascender: CGFloat { nsFont.ascender }
        var descent: CGFloat { -nsFont.descender }
        var capHeight: CGFloat { nsFont.capHeight }
        /// Invisible leading between the top of the line box and the top of the capitals.
        var capTrim: CGFloat { ascender - capHeight }

        /// Height of the first ink of a line above its baseline: the capitals, or for a role
        /// whose first ink is figures (the clock) the figures, which rise above the capitals in
        /// SF Rounded. Measured from the glyph outlines, not typed in.
        var inkHeight: CGFloat {
            guard self == .display else { return capHeight }
            let figures = "0123456789" as NSString
            let bounds = figures.boundingRect(
                with: CGSize(width: 1000, height: 1000), options: [.usesDeviceMetrics],
                attributes: [.font: nsFont]
            )
            return max(capHeight, bounds.height)
        }
    }

    /// Tracking of the section headers, the only role that carries any.
    static let headerTracking: CGFloat = 0.5

    /// Symbol sizes, on the same scale as the text.
    enum Symbol {
        static let small: CGFloat = 11
        static let regular: CGFloat = 13
        static let prominent: CGFloat = 16
        static let primary: CGFloat = 22
    }
}

extension View {
    /// Draws a text in a role: its font, and the line spacing of a multi-line role.
    func notchType(_ role: NotchType.Role) -> some View {
        font(role.font).lineSpacing(role.lineSpacing)
    }

    /// Trims the invisible leading of a text that borders a section edge or the island edge,
    /// so a spacing token measures from the capitals (top) or the baseline (bottom). The trim
    /// is read from the text's own baselines at layout time, not from font metrics, so it is
    /// exact for whatever SwiftUI draws. A scroll view has no baseline, so `fromFont: true`
    /// trims it by the role's font metrics instead (within about half a point).
    @ViewBuilder
    func textBoxTrim(
        _ role: NotchType.Role, top: Bool = false, bottom: Bool = false, fromFont: Bool = false
    ) -> some View {
        if fromFont {
            padding(.top, top ? -role.capTrim : 0).padding(.bottom, bottom ? -role.descent : 0)
        } else {
            TextBoxTrimLayout(capHeight: role.inkHeight, top: top, bottom: bottom) { self }
        }
    }
}

/// Shrinks its one subview's box to the capitals (top) and/or to the last baseline (bottom),
/// and passes the baselines through so a stack can still align on them.
struct TextBoxTrimLayout: Layout {
    let capHeight: CGFloat
    let top: Bool
    let bottom: Bool

    private func trims(_ subview: LayoutSubview, _ proposal: ProposedViewSize) -> (top: CGFloat, bottom: CGFloat) {
        let dims = subview.dimensions(in: proposal)
        let topTrim = top ? max(0, dims[.firstTextBaseline] - capHeight) : 0
        let bottomTrim = bottom ? max(0, dims.height - dims[.lastTextBaseline]) : 0
        return (topTrim, bottomTrim)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let size = subview.sizeThatFits(proposal)
        let cut = trims(subview, proposal)
        return CGSize(width: size.width, height: max(0, size.height - cut.top - cut.bottom))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let cut = trims(subview, proposal)
        subview.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY - cut.top),
            anchor: .topLeading,
            proposal: proposal
        )
    }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
        subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
        guard let subview = subviews.first, guide == .firstTextBaseline || guide == .lastTextBaseline else {
            return nil
        }
        let dims = subview.dimensions(in: proposal)
        return dims[guide] - trims(subview, proposal).top
    }
}

extension View {
    /// Centres this view on the capitals of `role` when it sits in a `.firstTextBaseline`
    /// stack: a glyph beside a line of text lines up with the letters, not with the baseline.
    func centredOnCaps(_ role: NotchType.Role) -> some View {
        alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + role.capHeight / 2 }
    }
}
