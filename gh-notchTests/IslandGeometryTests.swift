@testable import gh_notch
import SwiftUI
import XCTest

final class IslandGeometryTests: XCTestCase {

    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

    private func notchedLayout() -> NotchLayout {
        let geometry = NotchGeometry(
            hasNotch: true,
            collapsedFrame: CGRect(x: (1512 - 200) / 2, y: 982 - 32, width: 200, height: 32),
            notchHeight: 32
        )
        return NotchLayout(geometry: geometry, screenFrame: screen)
    }

    // MARK: - Per state

    func testCollapsedGeometryIsTheNotchWithNoShoulder() {
        let layout = notchedLayout()
        let geo = layout.islandGeometry(for: .collapsed)
        XCTAssertEqual(geo.width, 200)
        XCTAssertEqual(geo.height, 32)
        XCTAssertEqual(geo.shoulder, 0)
        XCTAssertEqual(geo.topLeft, 0)
        XCTAssertEqual(geo.topRight, 0)
        XCTAssertEqual(geo.bottomLeft, 10)
        XCTAssertEqual(geo.bottomRight, 10)
    }

    func testEveryStateTakesItsSizeFromTheLayout() {
        let layout = notchedLayout()
        let states: [NotchState] = [
            .collapsed, .peek(PeekContent(id: "a")), .hud(.volume), .activity(ActivityID(raw: "t")), .expanded
        ]
        for state in states {
            let size = layout.islandSize(for: state, contentHeight: 300)
            let geo = layout.islandGeometry(for: state, contentHeight: 300)
            XCTAssertEqual(geo.width, size.width, "\(state)")
            XCTAssertEqual(geo.height, size.height, "\(state)")
        }
    }

    func testRadiiGrowAndShoulderAppearsAsTheIslandOpens() {
        let layout = notchedLayout()
        let collapsed = layout.islandGeometry(for: .collapsed)
        let peek = layout.islandGeometry(for: .peek(PeekContent(id: "a")))
        let expanded = layout.islandGeometry(for: .expanded, contentHeight: 300)
        XCTAssertLessThan(collapsed.bottomLeft, peek.bottomLeft)
        XCTAssertLessThan(peek.bottomLeft, expanded.bottomLeft)
        XCTAssertEqual(collapsed.shoulder, 0)
        XCTAssertGreaterThan(peek.shoulder, 0)
        XCTAssertGreaterThan(expanded.shoulder, peek.shoulder)
    }

    func testGeometryHasNoPixelLiteralSizes() {
        // A different notch gives a different island: nothing is pinned to one screen.
        let wide = NotchLayout(
            geometry: NotchGeometry(
                hasNotch: true,
                collapsedFrame: CGRect(x: 600, y: 940, width: 260, height: 42),
                notchHeight: 42
            ),
            screenFrame: screen
        )
        XCTAssertEqual(wide.islandGeometry(for: .collapsed).width, 260)
        XCTAssertEqual(wide.islandGeometry(for: .collapsed).height, 42)
    }

    // MARK: - Sanitising and clamping

    func testRadiiClampToHalfTheShorterSide() {
        let geo = IslandGeometry(
            width: 100, height: 40, topLeft: 99, topRight: 99, bottomLeft: 99, bottomRight: 99, shoulder: 99
        )
        XCTAssertEqual(geo.topLeft, 20)
        XCTAssertEqual(geo.topRight, 20)
        XCTAssertEqual(geo.bottomLeft, 20)
        XCTAssertEqual(geo.bottomRight, 20)
        XCTAssertEqual(geo.shoulder, 20)
    }

    func testNegativeAndNonFiniteInputsAreGuarded() {
        let geo = IslandGeometry(
            width: .nan, height: -5, topLeft: .infinity, topRight: -.infinity,
            bottomLeft: -3, bottomRight: .nan, shoulder: -1
        )
        XCTAssertEqual(geo, IslandGeometry(width: 0, height: 0))
        let partial = IslandGeometry(width: 80, height: 30, bottomLeft: .nan, bottomRight: -4)
        XCTAssertEqual(partial.bottomLeft, 0)
        XCTAssertEqual(partial.bottomRight, 0)
        XCTAssertEqual(partial.width, 80)
    }

    func testNormalizedReclampsAfterArithmetic() {
        let big = IslandGeometry(width: 200, height: 100, bottomLeft: 40)
        var shrunk = big
        shrunk.height = 20 // spring undershoot: the radius no longer fits
        XCTAssertEqual(shrunk.bottomLeft, 40)
        XCTAssertEqual(shrunk.normalized.bottomLeft, 10)
        var negative = big
        negative.shoulder = -2
        XCTAssertEqual(negative.normalized.shoulder, 0)
    }

    // MARK: - Animatable data

    func testVectorArithmeticCoversEveryComponent() {
        let first = IslandGeometry(
            width: 200, height: 40, topLeft: 1, topRight: 2, bottomLeft: 3, bottomRight: 4, shoulder: 5
        )
        let second = IslandGeometry(
            width: 100, height: 20, topLeft: 2, topRight: 4, bottomLeft: 6, bottomRight: 8, shoulder: 6
        )
        let sum = first + second
        XCTAssertEqual(sum.width, 300)
        XCTAssertEqual(sum.height, 60)
        XCTAssertEqual(sum.topLeft, 3)
        XCTAssertEqual(sum.topRight, 6)
        XCTAssertEqual(sum.bottomLeft, 9)
        XCTAssertEqual(sum.bottomRight, 12)
        XCTAssertEqual(sum.shoulder, 11)
        XCTAssertEqual(sum - second, first)

        var half = first
        half.scale(by: 0.5)
        XCTAssertEqual(half.width, 100)
        XCTAssertEqual(half.shoulder, 2.5)
        XCTAssertEqual(IslandGeometry.zero + first, first)
        let expected: Double = 40_000 + 1_600 + 55
        XCTAssertEqual(first.magnitudeSquared, expected, accuracy: 0.001)
    }

    func testAnimatableDataRoundTripsThroughTheShape() {
        let geo = IslandGeometry(
            width: 380, height: 300, topLeft: 2, topRight: 3, bottomLeft: 22, bottomRight: 21, shoulder: 10
        )
        var shape = IslandShape(geometry: .zero)
        shape.animatableData = geo
        XCTAssertEqual(shape.animatableData, geo)
        XCTAssertEqual(shape.geometry, geo)
    }

    func testInterpolationMovesSizeAndEveryRadiusTogether() {
        let from = IslandGeometry(width: 200, height: 32, bottomLeft: 10, bottomRight: 10)
        let to = IslandGeometry(width: 380, height: 300, bottomLeft: 22, bottomRight: 22, shoulder: 10)
        var mid = to - from
        mid.scale(by: 0.5)
        let halfway = from + mid
        XCTAssertEqual(halfway.width, 290, accuracy: 0.001)
        XCTAssertEqual(halfway.height, 166, accuracy: 0.001)
        XCTAssertEqual(halfway.bottomLeft, 16, accuracy: 0.001)
        XCTAssertEqual(halfway.shoulder, 5, accuracy: 0.001)
    }

    // MARK: - Shape stays inside the panel

    private func assertInside(_ geo: IslandGeometry, rect: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        let path = IslandShape(geometry: geo).path(in: rect)
        let box = path.boundingRect
        guard !path.isEmpty else { return }
        let slack: CGFloat = 0.5
        XCTAssertGreaterThanOrEqual(box.minX, rect.minX - slack, file: file, line: line)
        XCTAssertLessThanOrEqual(box.maxX, rect.maxX + slack, file: file, line: line)
        XCTAssertGreaterThanOrEqual(box.minY, rect.minY - slack, file: file, line: line)
        XCTAssertLessThanOrEqual(box.maxY, rect.maxY + slack, file: file, line: line)
    }

    func testPathStaysWithinBoundsForExtremeSizes() {
        let rect = CGRect(x: 0, y: 0, width: 440, height: 600)
        let extremes: [IslandGeometry] = [
            IslandGeometry(width: 100_000, height: 100_000, topLeft: 9_000, bottomLeft: 9_000, shoulder: 9_000),
            IslandGeometry(width: 440, height: 600, bottomLeft: 300, bottomRight: 300, shoulder: 300),
            IslandGeometry(width: 0.001, height: 0.001, bottomLeft: 50, shoulder: 50),
            IslandGeometry(width: 380, height: 4, bottomLeft: 22, bottomRight: 22, shoulder: 10),
            IslandGeometry(width: 435, height: 300, bottomLeft: 22, bottomRight: 22, shoulder: 40),
            IslandGeometry(width: .infinity, height: .nan, shoulder: .infinity)
        ]
        for geo in extremes {
            assertInside(geo, rect: rect)
        }
        var raw = IslandGeometry(width: 380, height: 300, bottomLeft: 22, shoulder: 10)
        raw.width = -50 // an undershooting spring can hand the shape an unclamped value
        raw.shoulder = -4
        assertInside(raw, rect: rect)
    }

    func testPathIsTopAnchoredAndHorizontallyCentred() {
        let rect = CGRect(x: 10, y: 20, width: 440, height: 600)
        let geo = IslandGeometry(width: 380, height: 300, bottomLeft: 22, bottomRight: 22, shoulder: 10)
        let box = IslandShape(geometry: geo).path(in: rect).boundingRect
        XCTAssertEqual(box.minY, rect.minY, accuracy: 0.5)
        XCTAssertEqual(box.maxY, rect.minY + 300, accuracy: 0.5)
        XCTAssertEqual(box.midX, rect.midX, accuracy: 0.5)
        // The shoulder flares 10pt past the body on each side at the top.
        XCTAssertEqual(box.width, 380 + 20, accuracy: 0.5)
    }

    func testCollapsedPathWithoutShoulderHasTheBodyWidth() {
        let rect = CGRect(x: 0, y: 0, width: 440, height: 600)
        let geo = IslandGeometry(width: 200, height: 32, bottomLeft: 10, bottomRight: 10)
        let box = IslandShape(geometry: geo).path(in: rect).boundingRect
        XCTAssertEqual(box.width, 200, accuracy: 0.5)
        XCTAssertEqual(box.height, 32, accuracy: 0.5)
    }

    func testZeroOrNonFiniteRectGivesAnEmptyPath() {
        let geo = IslandGeometry(width: 200, height: 32)
        XCTAssertTrue(IslandShape(geometry: geo).path(in: .zero).isEmpty)
        XCTAssertTrue(IslandShape(geometry: geo).path(in: CGRect(x: 0, y: 0, width: CGFloat.nan, height: 40)).isEmpty)
    }
}
