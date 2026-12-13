import CoreGraphics

// The scale steps are named s, m and l on purpose: they are the names the spacing spec uses.
// swiftlint:disable identifier_name

/// Every padding, gap and column width of the island, in points on a 4 pt grid. Views name
/// the role (`panelSide`, `section`), never a scale step, so one role can move without the
/// others. `tools/layout-check.py` reads this file with a regex, so each value stays a plain
/// `static let name: CGFloat = <number or another name>` on one line. The one rule for views
/// is in CLAUDE.md and enforced by `tools/no-layout-literals.sh`.
enum NotchSpacing {
    // MARK: Scale
    /// The only sub-grid step: two lines of one block read as one unit.
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24

    // MARK: Roles
    /// Expanded content column, left and right.
    static let panelSide: CGFloat = l
    /// Notch band bottom to the command field top.
    static let panelTop: CGFloat = m
    /// Last baseline of the status row to the island bottom.
    static let panelBottom: CGFloat = xl
    /// Section edge (box edge, last baseline) to a divider, and divider to the next first ink.
    static let section: CGFloat = m
    /// Section header baseline to the first ink or box of its content.
    static let header: CGFloat = s
    /// Calendar rows, scrubber bar to its time labels.
    static let row: CGFloat = xs
    /// Title to artist, peek title to subtitle.
    static let line: CGFloat = xxs
    /// Icon to label, field icon to text, art tile to text in the peek.
    static let inline: CGFloat = s
    /// Art to text block in the Now Playing card, battery group to the gear.
    static let group: CGFloat = m
    /// Command field horizontal padding.
    static let controlH: CGFloat = m
    /// Command field vertical padding.
    static let controlV: CGFloat = s
    /// Fixed width of the field icon and of the answer badge, so the two columns line up.
    /// A size, not a gap; it lives here because it sets column alignment.
    static let iconColumn: CGFloat = 16
    /// Ink of time and battery to the island edge, in every state that shows the flanks.
    static let flankGap: CGFloat = m
    /// Wing content and peek row content to the island side and bottom.
    static let islandInset: CGFloat = m

    /// Every token that must sit on the 4 pt grid (all but `line`, which is the 2 pt step).
    static let gridTokens: [CGFloat] = [
        xs, s, m, l, xl, panelSide, panelTop, panelBottom, section, header, row, inline, group,
        controlH, controlV, iconColumn, flankGap, islandInset
    ]
}
// swiftlint:enable identifier_name
