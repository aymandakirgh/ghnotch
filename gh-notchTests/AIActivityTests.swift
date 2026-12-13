@testable import gh_notch
import XCTest

final class AIActivityLogicTests: XCTestCase {

    private typealias Logic = AIActivityLogic

    func testPhaseMapsStreamPhases() {
        XCTAssertEqual(Logic.phase(of: .idle), .idle)
        XCTAssertEqual(Logic.phase(of: .thinking), .running)
        XCTAssertEqual(Logic.phase(of: .streaming), .running)
        XCTAssertEqual(Logic.phase(of: .done), .finished)
        XCTAssertEqual(Logic.phase(of: .error("x")), .failed)
    }

    func testStartingActivatesAndThinkingToStreamingDoesNothing() {
        XCTAssertEqual(Logic.effects(from: .idle, to: .running, hasAnswer: false), [.activate])
        XCTAssertEqual(Logic.effects(from: .finished, to: .running, hasAnswer: false), [.activate])
        XCTAssertEqual(Logic.effects(from: .failed, to: .running, hasAnswer: false), [.activate])
        XCTAssertEqual(Logic.effects(from: .running, to: .running, hasAnswer: false), [])
    }

    func testFinishingPeeksOnlyWhenThereIsAnAnswer() {
        XCTAssertEqual(Logic.effects(from: .running, to: .finished, hasAnswer: true), [.complete])
        XCTAssertEqual(Logic.effects(from: .running, to: .finished, hasAnswer: false), [.deactivate])
    }

    func testCancelAndFailureDeactivate() {
        XCTAssertEqual(Logic.effects(from: .running, to: .idle, hasAnswer: false), [.deactivate])
        XCTAssertEqual(Logic.effects(from: .running, to: .failed, hasAnswer: false), [.deactivate])
        XCTAssertEqual(Logic.effects(from: .idle, to: .idle, hasAnswer: false), [])
        XCTAssertEqual(Logic.effects(from: .finished, to: .idle, hasAnswer: true), [])
    }

    func testAnswerInFlightOutranksMusicAndMusicReturns() {
        XCTAssertEqual(ActivityPriority.resting(ai: true, base: .nowPlaying), .ai)
        XCTAssertEqual(ActivityPriority.resting(ai: true, base: nil), .ai)
        XCTAssertEqual(ActivityPriority.resting(ai: false, base: .nowPlaying), .nowPlaying)
        XCTAssertNil(ActivityPriority.resting(ai: false, base: nil))
    }

    func testAnswerPeekIdentityAndLayout() {
        let peek = PeekContent.aiAnswer(token: 3)
        XCTAssertTrue(peek.isAIAnswer)
        XCTAssertFalse(peek.isNowPlaying)
        XCTAssertTrue(peek.usesRowLayout)
        XCTAssertEqual(peek.duration, 4.0)
        XCTAssertNotEqual(PeekContent.aiAnswer(token: 4), peek, "a second answer restarts the timer")
        XCTAssertTrue(PeekContent.nowPlaying(trackIdentity: "t").usesRowLayout)
        XCTAssertFalse(PeekContent(id: "demo").usesRowLayout)
    }

    func testAnswerPeekIsSizedLikeTheTrackPeek() {
        let geometry = NotchGeometry(
            hasNotch: true,
            collapsedFrame: CGRect(x: 656, y: 950, width: 200, height: 32),
            notchHeight: 32
        )
        let layout = NotchLayout(geometry: geometry, screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982))
        let ai = layout.islandSize(for: .peek(.aiAnswer(token: 1)), peekTextWidth: 150)
        XCTAssertEqual(ai, layout.nowPlayingPeekSize(textWidth: 150))
    }
}

@MainActor
final class AIActivityViewModelTests: XCTestCase {

    private func makeViewModel() -> NotchViewModel {
        NotchViewModel(durations: TransientDurations(peek: 0.2, hud: 0.2, activity: 0.2))
    }

    func testAnAnswerInFlightRestsTheIslandAndCollapseLandsOnIt() {
        let viewModel = makeViewModel()
        viewModel.handle(.tap)
        viewModel.applyAI(.activate) // posted while expanded: ignored, but it rests the island
        XCTAssertTrue(viewModel.isExpanded)
        XCTAssertEqual(viewModel.restingActivity, .ai)
        viewModel.handle(.escape)
        XCTAssertEqual(viewModel.state, .activity(.ai))
    }

    func testFinishedAnswerPeeksThenSettlesCollapsed() async {
        let viewModel = makeViewModel()
        viewModel.applyAI(.activate)
        XCTAssertEqual(viewModel.state, .activity(.ai))
        viewModel.applyAI(.complete, answerLine: "Hello")
        guard case .peek(let content) = viewModel.state else { return XCTFail("expected a peek") }
        XCTAssertTrue(content.isAIAnswer)
        XCTAssertFalse(viewModel.aiActive)
        viewModel.handle(.timeout(.peek))
        XCTAssertEqual(viewModel.state, .collapsed)
    }

    func testMusicYieldsToTheAnswerAndReturnsAfterItsPeek() {
        let viewModel = makeViewModel()
        viewModel.setRestingActivity(.nowPlaying)
        viewModel.handle(.activityPosted(.nowPlaying))
        viewModel.applyAI(.activate)
        XCTAssertEqual(viewModel.state, .activity(.ai))
        XCTAssertEqual(viewModel.restingActivity, .ai)
        viewModel.applyAI(.complete, answerLine: "Hello")
        guard case .peek = viewModel.state else { return XCTFail("expected a peek") }
        XCTAssertEqual(viewModel.restingActivity, .nowPlaying)
        viewModel.handle(.timeout(.peek))
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
    }

    func testCancellingAnAnswerHandsTheIslandBackToTheMusic() {
        let viewModel = makeViewModel()
        viewModel.setRestingActivity(.nowPlaying)
        viewModel.handle(.activityPosted(.nowPlaying))
        viewModel.applyAI(.activate)
        viewModel.applyAI(.deactivate)
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
    }

    func testCancellingWithoutMusicCollapses() {
        let viewModel = makeViewModel()
        viewModel.applyAI(.activate)
        viewModel.applyAI(.deactivate)
        XCTAssertEqual(viewModel.state, .collapsed)
    }

    func testMusicStoppingWhileAnAnswerRunsLeavesTheAnswerUp() {
        let viewModel = makeViewModel()
        viewModel.setRestingActivity(.nowPlaying)
        viewModel.handle(.activityPosted(.nowPlaying))
        viewModel.applyAI(.activate)
        viewModel.setRestingActivity(nil)
        viewModel.handle(.activityDismissed(.nowPlaying))
        XCTAssertEqual(viewModel.state, .activity(.ai))
        viewModel.applyAI(.deactivate)
        XCTAssertEqual(viewModel.state, .collapsed)
    }
}

final class CommandBarKeyLogicTests: XCTestCase {

    func testArrowsAlwaysWalkTheHistory() {
        for busy in [false, true] {
            XCTAssertEqual(CommandBarKeyLogic.action(for: .up, isBusy: busy), .historyPrevious)
            XCTAssertEqual(CommandBarKeyLogic.action(for: .down, isBusy: busy), .historyNext)
        }
    }

    func testEscapeStopsAnAnswerFirstAndOnlyThenClosesThePanel() {
        XCTAssertEqual(CommandBarKeyLogic.action(for: .escape, isBusy: true), .cancelStream)
        XCTAssertEqual(CommandBarKeyLogic.action(for: .escape, isBusy: false), .collapse)
    }
}

final class AIMotionLogicTests: XCTestCase {

    func testSweepPhaseLoopsOverItsPeriod() {
        XCTAssertEqual(SweepLogic.phase(at: 0, period: 1.6), 0, accuracy: 1e-9)
        XCTAssertEqual(SweepLogic.phase(at: 0.8, period: 1.6), 0.5, accuracy: 1e-9)
        XCTAssertEqual(SweepLogic.phase(at: 1.6 * 7 + 0.4, period: 1.6), 0.25, accuracy: 1e-9)
        XCTAssertEqual(SweepLogic.phase(at: -0.4, period: 1.6), 0.75, accuracy: 1e-9)
        XCTAssertEqual(SweepLogic.phase(at: 5, period: 0), 0)
        XCTAssertEqual(SweepLogic.phase(at: .infinity, period: 1.6), 0)
    }

    func testTheThinkingSweepUsesTheDocumentedPeriod() {
        XCTAssertEqual(MotionTuning.thinkingSweepPeriod, 1.6)
        XCTAssertEqual(MotionTuning.chunkFadeDuration, 0.12)
    }

    func testThinkingOrbBreathesAroundOneAndRepeats() {
        let period = MotionTuning.orbBreathPeriod
        let top = OrbLogic.frame(mode: .thinking, time: period / 4, sincePulse: 0)
        let bottom = OrbLogic.frame(mode: .thinking, time: 3 * period / 4, sincePulse: 0)
        XCTAssertEqual(top.scale, 1 + MotionTuning.orbBreathDepth, accuracy: 1e-9)
        XCTAssertEqual(bottom.scale, 1 - MotionTuning.orbBreathDepth, accuracy: 1e-9)
        XCTAssertGreaterThan(top.glow, bottom.glow)
        let again = OrbLogic.frame(mode: .thinking, time: period / 4 + 3 * period, sincePulse: 0)
        XCTAssertEqual(again.scale, top.scale, accuracy: 1e-9)
    }

    func testStreamingOrbPulsesOnAChunkAndRelaxes() {
        let fresh = OrbLogic.frame(mode: .streaming, time: 10, sincePulse: 0)
        let later = OrbLogic.frame(mode: .streaming, time: 10.2, sincePulse: 0.2)
        let settled = OrbLogic.frame(mode: .streaming, time: 12, sincePulse: 2)
        XCTAssertEqual(fresh.scale, 1 + MotionTuning.orbPulseGain, accuracy: 1e-9)
        XCTAssertGreaterThan(fresh.scale, later.scale)
        XCTAssertGreaterThan(later.scale, settled.scale)
        XCTAssertEqual(settled.scale, 1, accuracy: 0.001)
        // No chunk yet: no pulse.
        XCTAssertEqual(OrbLogic.frame(mode: .streaming, time: 1, sincePulse: .infinity).scale, 1, accuracy: 1e-9)
    }

    func testRestOrbDoesNotMove() {
        let first = OrbLogic.frame(mode: .rest, time: 3, sincePulse: 0)
        XCTAssertEqual(first, OrbLogic.frame(mode: .rest, time: 9, sincePulse: 4))
    }
}
