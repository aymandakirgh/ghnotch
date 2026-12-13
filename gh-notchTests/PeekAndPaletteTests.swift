@testable import gh_notch
import XCTest

final class PeekAndPaletteTests: XCTestCase {

    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    private func layout(notchWidth: CGFloat = 200, hasNotch: Bool = true) -> NotchLayout {
        let geometry = NotchGeometry(
            hasNotch: hasNotch,
            collapsedFrame: CGRect(x: (1512 - notchWidth) / 2, y: 982 - 32, width: notchWidth, height: 32),
            notchHeight: 32
        )
        return NotchLayout(geometry: geometry, screenFrame: screen)
    }

    // MARK: - Peek island

    func testPeekGrowsTallerThanTheNotchBandByTheContentRow() {
        let size = layout().nowPlayingPeekSize(textWidth: 120)
        XCTAssertEqual(size.height, 32 + NotchLayout.Metrics.standard.peekRowHeight)
    }

    func testPeekWidthHugsItsContentBetweenTheFloorAndTheCap() {
        let metrics = NotchLayout.Metrics.standard
        let chrome = 2 * metrics.peekInset + metrics.peekArtSize + metrics.peekArtGap
        let floor = 200 + 2 * metrics.peekMinWing

        // Short text: the notch plus the minimum wings.
        XCTAssertEqual(layout().nowPlayingPeekSize(textWidth: 10).width, floor)
        // In between: exactly the content row.
        XCTAssertEqual(layout().nowPlayingPeekSize(textWidth: 190).width, chrome + 190)
        // Long text scrolls as a marquee instead of growing the island past the cap.
        XCTAssertEqual(layout().nowPlayingPeekSize(textWidth: 900).width, metrics.peekMaxWidth)
    }

    func testPeekIsNeverWiderThanThePanelOrNarrowerThanTheNotch() {
        let wide = layout(notchWidth: 420)
        let size = wide.nowPlayingPeekSize(textWidth: 10)
        XCTAssertGreaterThanOrEqual(size.width, 420)
        XCTAssertLessThanOrEqual(size.width, wide.panelFrame().width)
    }

    func testPeekIgnoresNonFiniteText() {
        let floor = 200 + 2 * NotchLayout.Metrics.standard.peekMinWing
        XCTAssertEqual(layout().nowPlayingPeekSize(textWidth: .nan).width, floor)
        XCTAssertEqual(layout().nowPlayingPeekSize(textWidth: -40).width, floor)
        XCTAssertLessThanOrEqual(layout().nowPlayingPeekSize(textWidth: .infinity).width,
                                 NotchLayout.Metrics.standard.peekMaxWidth)
    }

    func testOnlyAMusicPeekUsesTheContentRowLayout() {
        let music = PeekContent.nowPlaying(trackIdentity: "a")
        let sized = layout().islandSize(for: .peek(music), peekTextWidth: 150)
        XCTAssertEqual(sized, layout().nowPlayingPeekSize(textWidth: 150))
        let plain = layout().islandSize(for: .peek(PeekContent(id: "demo")), peekTextWidth: 150)
        XCTAssertEqual(plain.height, 32 + NotchLayout.Metrics.standard.transientExtraHeight)
    }

    // MARK: - Opaque fill

    func testCollapsedPillIsDrawnOnEveryDisplayWhateverTheBlendSetting() {
        XCTAssertTrue(IslandFill.isVisible(state: .collapsed, hasNotch: true, blendCollapsed: true))
        XCTAssertTrue(IslandFill.isVisible(state: .collapsed, hasNotch: false, blendCollapsed: true))
        XCTAssertTrue(IslandFill.isVisible(state: .collapsed, hasNotch: false, blendCollapsed: false))
    }

    func testEveryOpenStateHasAFill() {
        let states: [NotchState] = [
            .expanded, .peek(PeekContent(id: "a")), .hud(.volume), .activity(ActivityID.nowPlaying)
        ]
        for state in states {
            XCTAssertTrue(IslandFill.isVisible(state: state, hasNotch: false, blendCollapsed: true), "\(state)")
        }
    }

    func testCollapsedIslandIsTheHardwareNotchRect() {
        let size = layout(notchWidth: 185).islandSize(for: .collapsed)
        XCTAssertEqual(size, CGSize(width: 185, height: 32))
    }

    // MARK: - Palette

    func testTextLevelsStepDownAndSitInTheContrastBands() {
        typealias Level = NotchPalette.Level
        XCTAssertEqual(Level.textPrimary, 0.92, accuracy: 0.02)
        XCTAssertTrue((0.55...0.60).contains(Level.textSecondary))
        XCTAssertTrue((0.35...0.40).contains(Level.textTertiary))
        XCTAssertGreaterThan(Level.textPrimary, Level.textSecondary)
        XCTAssertGreaterThan(Level.textSecondary, Level.textTertiary)
    }
}
