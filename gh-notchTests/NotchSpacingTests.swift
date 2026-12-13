import AppKit
@testable import gh_notch
import XCTest

final class NotchSpacingTests: XCTestCase {

    func testEveryTokenButLineSitsOnTheFourPointGrid() {
        for value in NotchSpacing.gridTokens {
            XCTAssertEqual(value.truncatingRemainder(dividingBy: 4), 0, "\(value) is off the 4 pt grid")
        }
        XCTAssertEqual(NotchSpacing.line, 2)
    }

    func testRolesMapOntoTheScaleTheSpecNames() {
        XCTAssertEqual(NotchSpacing.panelSide, 16)
        XCTAssertEqual(NotchSpacing.panelTop, 12)
        XCTAssertEqual(NotchSpacing.panelBottom, 24)
        XCTAssertEqual(NotchSpacing.section, 12)
        XCTAssertEqual(NotchSpacing.header, 8)
        XCTAssertEqual(NotchSpacing.row, 4)
        XCTAssertEqual(NotchSpacing.inline, 8)
        XCTAssertEqual(NotchSpacing.group, 12)
        XCTAssertEqual(NotchSpacing.controlH, 12)
        XCTAssertEqual(NotchSpacing.controlV, 8)
        XCTAssertEqual(NotchSpacing.iconColumn, 16)
        XCTAssertEqual(NotchSpacing.flankGap, 12)
        XCTAssertEqual(NotchSpacing.islandInset, 12)
    }

    func testTextRolesDoNotGoBelowTenPoints() {
        for role in NotchType.Role.allCases {
            XCTAssertGreaterThanOrEqual(role.size, 10, "\(role)")
            XCTAssertGreaterThan(role.capHeight, 0)
            XCTAssertGreaterThan(role.capTrim, 0)
            XCTAssertGreaterThan(role.descent, 0)
        }
    }

    func testTheMenuBarRoleIsTheSystemMenuBarFont() {
        XCTAssertEqual(NotchType.Role.menuBar.size, NSFont.menuBarFont(ofSize: 0).pointSize)
    }

    func testPeekRowIsTheArtTileBetweenItsInsets() {
        let metrics = NotchLayout.Metrics.standard
        XCTAssertEqual(
            metrics.peekRowHeight,
            NotchSpacing.s + metrics.peekArtSize + NotchSpacing.islandInset
        )
    }
}
