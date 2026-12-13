@testable import gh_notch
import SwiftUI
import XCTest

final class NotchMotionTests: XCTestCase {

    private let peek = NotchState.peek(PeekContent(id: "p"))
    private let hud = NotchState.hud(.volume)
    private let activity = NotchState.activity(ActivityID(raw: "t"))

    private var allStates: [NotchState] {
        [.collapsed, peek, hud, activity, .expanded]
    }

    // MARK: - Role selection

    func testIntoALargerIslandIsOpen() {
        XCTAssertEqual(NotchMotion.role(from: .collapsed, to: .expanded), .open)
        XCTAssertEqual(NotchMotion.role(from: .collapsed, to: peek), .open)
        XCTAssertEqual(NotchMotion.role(from: .collapsed, to: hud), .open)
        XCTAssertEqual(NotchMotion.role(from: peek, to: .expanded), .open)
        XCTAssertEqual(NotchMotion.role(from: hud, to: .expanded), .open)
        XCTAssertEqual(NotchMotion.role(from: activity, to: .expanded), .open)
    }

    func testIntoCollapsedIsCloseExceptAnActivityLeaving() {
        XCTAssertEqual(NotchMotion.role(from: .expanded, to: .collapsed), .close)
        XCTAssertEqual(NotchMotion.role(from: peek, to: .collapsed), .close)
        XCTAssertEqual(NotchMotion.role(from: hud, to: .collapsed), .close)
        XCTAssertEqual(NotchMotion.role(from: activity, to: .collapsed), .retract)
    }

    func testExpandedDownToATransientCloses() {
        XCTAssertEqual(NotchMotion.role(from: .expanded, to: peek), .close)
        XCTAssertEqual(NotchMotion.role(from: .expanded, to: hud), .close)
        XCTAssertEqual(NotchMotion.role(from: .expanded, to: activity), .close)
    }

    func testActivityAppearingFromCollapsedWidens() {
        XCTAssertEqual(NotchMotion.role(from: .collapsed, to: activity), .widen)
    }

    func testBetweenTransientsWidenIntoAnActivityAndRetractOutOfOne() {
        XCTAssertEqual(NotchMotion.role(from: peek, to: activity), .widen)
        XCTAssertEqual(NotchMotion.role(from: hud, to: activity), .widen)
        XCTAssertEqual(NotchMotion.role(from: activity, to: peek), .retract)
        XCTAssertEqual(NotchMotion.role(from: activity, to: hud), .retract)
        XCTAssertEqual(NotchMotion.role(from: peek, to: hud), .widen)
        XCTAssertEqual(NotchMotion.role(from: hud, to: peek), .widen)
    }

    func testEveryStatePairHasARoleAndSameStateWidens() {
        for old in allStates {
            for new in allStates {
                let role = NotchMotion.role(from: old, to: new)
                XCTAssertTrue(MotionRole.allCases.contains(role), "\(old) -> \(new)")
                if old == new {
                    XCTAssertEqual(role, .widen, "\(old) -> \(new)")
                }
            }
        }
    }

    func testRolesAreDirectional() {
        for state in allStates where state != .collapsed {
            let up = NotchMotion.role(from: .collapsed, to: state)
            let down = NotchMotion.role(from: state, to: .collapsed)
            XCTAssertNotEqual(up, down, "\(state)")
        }
    }

    // MARK: - Reduce Motion

    func testReduceMotionReplacesEverySpringWithTheShortEase() {
        for role in MotionRole.allCases {
            let reduced = NotchMotion.animation(for: role, reduceMotion: true)
            let normal = NotchMotion.animation(for: role, reduceMotion: false)
            XCTAssertEqual(reduced, NotchMotion.reducedMotion, "\(role)")
            XCTAssertNotEqual(normal, NotchMotion.reducedMotion, "\(role)")
        }
        XCTAssertEqual(NotchMotion.reducedMotion, .easeOut(duration: 0.15))
        XCTAssertEqual(NotchMotion.contentInAnimation(reduceMotion: true), NotchMotion.reducedMotion)
        XCTAssertEqual(NotchMotion.contentOutAnimation(reduceMotion: true), NotchMotion.reducedMotion)
    }

    func testSpringsMapTheTuningConstants() {
        for role in MotionRole.allCases {
            let spec = MotionTuning.spec(for: role)
            XCTAssertEqual(
                NotchMotion.spring(for: role),
                Animation.spring(response: spec.response, dampingFraction: spec.dampingFraction),
                "\(role)"
            )
        }
    }

    // MARK: - Pointer scale

    func testCollapsedNeverScalesAndOtherStatesFollowThePointer() {
        XCTAssertEqual(NotchMotion.islandScale(for: .collapsed, pointerInside: true, pressed: true), 1)
        XCTAssertEqual(NotchMotion.islandScale(for: .expanded, pointerInside: false, pressed: false), 1)
        let hovered = NotchMotion.islandScale(for: .expanded, pointerInside: true, pressed: false)
        let pressedOpen = NotchMotion.islandScale(for: .expanded, pointerInside: true, pressed: true)
        let pressedPeek = NotchMotion.islandScale(for: peek, pointerInside: false, pressed: true)
        XCTAssertEqual(hovered, 1.06, accuracy: 0.001)
        XCTAssertEqual(pressedOpen, 0.95, accuracy: 0.001)
        XCTAssertEqual(pressedPeek, 0.95, accuracy: 0.001)
    }

    // MARK: - Spring maths (same simulation as tools/motion-check.sh)

    func testSpringSpecUsesSwiftUIsMassOneMapping() {
        let spec = SpringSpec(response: 0.5, dampingFraction: 0.8)
        XCTAssertEqual(spec.stiffness, pow(2 * Double.pi / 0.5, 2), accuracy: 1e-9)
        XCTAssertEqual(spec.damping, 4 * Double.pi * 0.8 / 0.5, accuracy: 1e-9)
    }

    func testSimulationOfKnownSprings() {
        // Critically damped never overshoots; ζ = 0.5 overshoots by exp(-π·ζ/√(1-ζ²)) = 16.3 %.
        let critical = SpringResponse.simulate(SpringSpec(response: 0.3, dampingFraction: 1))
        XCTAssertEqual(critical.overshootPercent, 0, accuracy: 0.001)
        let lively = SpringResponse.simulate(SpringSpec(response: 0.3, dampingFraction: 0.5))
        XCTAssertEqual(lively.overshootPercent, 16.3, accuracy: 0.2)
    }

    func testEveryRoleMeetsItsTarget() {
        for role in MotionRole.allCases {
            let result = SpringResponse.simulate(MotionTuning.spec(for: role))
            let target = MotionTargets.target(for: role)
            XCTAssertTrue(
                result.meets(target),
                "\(role): overshoot \(result.overshootPercent) %, settle \(result.settleSeconds) s"
            )
        }
    }

    func testCloseSettlesFasterThanOpen() {
        let open = SpringResponse.simulate(MotionTuning.spec(for: .open))
        let close = SpringResponse.simulate(MotionTuning.spec(for: .close))
        XCTAssertLessThan(close.settleSeconds, open.settleSeconds)
    }

    func testRetractUndershootsAndWidenDoesNot() {
        XCTAssertGreaterThanOrEqual(SpringResponse.simulate(MotionTuning.spec(for: .retract)).overshootPercent, 4)
        XCTAssertLessThanOrEqual(SpringResponse.simulate(MotionTuning.spec(for: .widen)).overshootPercent, 2)
    }

    func testContentLeadsByTheShellDelay() {
        XCTAssertTrue(MotionTargets.contentDelayRange.contains(MotionTuning.contentInDelay))
    }

    func testStageValues() {
        XCTAssertEqual(IslandContentStage.hidden.opacity, 0)
        XCTAssertEqual(IslandContentStage.hidden.blur, 10)
        XCTAssertEqual(IslandContentStage.hidden.scaleX, 0.75)
        XCTAssertEqual(IslandContentStage.shown.opacity, 1)
        XCTAssertEqual(IslandContentStage.shown.blur, 0)
        XCTAssertEqual(IslandContentStage.shown.scaleX, 1)
        var stage = IslandContentStage.hidden
        stage.animatableData = IslandContentStage.shown.animatableData
        XCTAssertEqual(stage.opacity, 1)
        XCTAssertEqual(stage.scaleX, 1)
    }
}
