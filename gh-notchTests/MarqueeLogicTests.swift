@testable import gh_notch
import XCTest

final class MarqueeLogicTests: XCTestCase {

    private func offset(text: Double, container: Double, at elapsed: Double) -> Double {
        MarqueeLogic.offset(textWidth: text, containerWidth: container, elapsed: elapsed)
    }

    func testConstantsMatchTheBrief() {
        XCTAssertEqual(MarqueeLogic.speed, 30)
        XCTAssertEqual(MarqueeLogic.hold, 1.5)
    }

    func testTextThatFitsNeverScrolls() {
        for elapsed in [0.0, 1.0, 10.0, 1000.0] {
            XCTAssertEqual(offset(text: 80, container: 100, at: elapsed), 0)
            XCTAssertEqual(offset(text: 100, container: 100, at: elapsed), 0)
        }
        XCTAssertFalse(MarqueeLogic.overflows(textWidth: 100.2, containerWidth: 100))
        XCTAssertTrue(MarqueeLogic.overflows(textWidth: 101, containerWidth: 100))
    }

    func testHoldsAtTheStartForOneAndAHalfSeconds() {
        XCTAssertEqual(offset(text: 300, container: 100, at: 0), 0)
        XCTAssertEqual(offset(text: 300, container: 100, at: 1.0), 0)
        XCTAssertEqual(offset(text: 300, container: 100, at: 1.5), 0)
    }

    func testScrollsAtThirtyPointsPerSecondAfterTheHold() {
        XCTAssertEqual(offset(text: 300, container: 100, at: 2.5), -30, accuracy: 1e-9)
        XCTAssertEqual(offset(text: 300, container: 100, at: 3.5), -60, accuracy: 1e-9)
        XCTAssertEqual(offset(text: 300, container: 100, at: 6.5), -150, accuracy: 1e-9)
    }

    func testLoopsBackToTheHoldAfterTextPlusGap() {
        let loop = MarqueeLogic.loopDuration(textWidth: 300)
        XCTAssertEqual(loop, 1.5 + (300 + MarqueeLogic.gap) / 30, accuracy: 1e-9)
        // Just before the wrap the copy is almost home; at the wrap it is back at rest.
        let almost = offset(text: 300, container: 100, at: loop - 0.01)
        XCTAssertEqual(almost, -(300 + MarqueeLogic.gap) + 0.3, accuracy: 1e-6)
        XCTAssertEqual(offset(text: 300, container: 100, at: loop), 0)
        XCTAssertEqual(offset(text: 300, container: 100, at: loop + 1.0), 0)
        XCTAssertEqual(offset(text: 300, container: 100, at: loop + 2.5), -30, accuracy: 1e-9)
    }

    func testOffsetNeverPositiveAndStaysWithinOnePeriod() {
        let period = 300 + MarqueeLogic.gap
        for step in 0..<500 {
            let value = offset(text: 300, container: 100, at: Double(step) * 0.07)
            XCTAssertLessThanOrEqual(value, 0)
            XCTAssertGreaterThanOrEqual(value, -period)
        }
    }

    func testDegenerateInputsDoNotScroll() {
        XCTAssertEqual(offset(text: 300, container: 0, at: 5), 0)
        XCTAssertEqual(offset(text: 300, container: -10, at: 5), 0)
        XCTAssertEqual(offset(text: .nan, container: 100, at: 5), 0)
        XCTAssertEqual(offset(text: 300, container: 100, at: .nan), 0)
        XCTAssertEqual(offset(text: 300, container: 100, at: -4), 0)
        XCTAssertEqual(MarqueeLogic.offset(textWidth: 300, containerWidth: 100, elapsed: 5, speed: 0), 0)
    }

    func testLeadingEdgeFadesOnlyOnceTheTextHasMoved() {
        XCTAssertFalse(MarqueeLogic.fadesLeadingEdge(offset: 0))
        XCTAssertTrue(MarqueeLogic.fadesLeadingEdge(offset: -12))
    }
}
