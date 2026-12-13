@testable import gh_notch
import XCTest

// MARK: - Pure effects

final class NowPlayingActivityLogicTests: XCTestCase {

    private func snap(_ phase: NowPlayingPhase, _ track: String? = "a") -> NowPlayingSnapshot {
        NowPlayingSnapshot(phase: phase, trackIdentity: phase == .none ? nil : track)
    }

    func testPhaseFollowsTrackAndPlayback() {
        XCTAssertEqual(NowPlayingActivityLogic.phase(of: .idle), .none)
        XCTAssertEqual(NowPlayingActivityLogic.phase(of: NowPlayingState(title: "T", isPlaying: true)), .playing)
        XCTAssertEqual(NowPlayingActivityLogic.phase(of: NowPlayingState(title: "T", isPlaying: false)), .paused)
        // Playing flag without any metadata is still nothing to show.
        XCTAssertEqual(NowPlayingActivityLogic.phase(of: NowPlayingState(isPlaying: true)), .none)
    }

    func testFirstTrackActivatesWithoutAPeek() {
        XCTAssertEqual(NowPlayingActivityLogic.effects(from: .idle, to: snap(.playing)), [.activate])
        XCTAssertEqual(NowPlayingActivityLogic.effects(from: .idle, to: snap(.paused)), [.activate])
    }

    func testNewTrackWhileShowingPeeks() {
        XCTAssertEqual(
            NowPlayingActivityLogic.effects(from: snap(.playing, "a"), to: snap(.playing, "b")),
            [.peek(trackIdentity: "b")]
        )
        // Skipping while paused announces the track too.
        XCTAssertEqual(
            NowPlayingActivityLogic.effects(from: snap(.paused, "a"), to: snap(.paused, "b")),
            [.peek(trackIdentity: "b")]
        )
    }

    func testPauseResumeAndPositionChangesDoNothing() {
        XCTAssertEqual(NowPlayingActivityLogic.effects(from: snap(.playing), to: snap(.paused)), [])
        XCTAssertEqual(NowPlayingActivityLogic.effects(from: snap(.paused), to: snap(.playing)), [])
        XCTAssertEqual(NowPlayingActivityLogic.effects(from: snap(.playing), to: snap(.playing)), [])
        XCTAssertEqual(NowPlayingActivityLogic.effects(from: .idle, to: .idle), [])
    }

    func testStopDeactivatesOnce() {
        XCTAssertEqual(NowPlayingActivityLogic.effects(from: snap(.playing), to: .idle), [.deactivate])
        XCTAssertEqual(NowPlayingActivityLogic.effects(from: snap(.paused), to: .idle), [.deactivate])
        XCTAssertEqual(NowPlayingActivityLogic.effects(from: .idle, to: .idle), [])
    }

    func testPausedTimerStartsOnPauseAndCancelsOnResumeOrStop() {
        let logic = NowPlayingActivityLogic.self
        XCTAssertEqual(logic.pausedTimer(from: snap(.playing), to: snap(.paused)), .start)
        XCTAssertEqual(logic.pausedTimer(from: .idle, to: snap(.paused)), .start)
        XCTAssertEqual(logic.pausedTimer(from: snap(.paused), to: snap(.paused)), .keep)
        XCTAssertEqual(logic.pausedTimer(from: snap(.paused, "a"), to: snap(.paused, "b")), .start)
        XCTAssertEqual(logic.pausedTimer(from: snap(.paused), to: snap(.playing)), .cancel)
        XCTAssertEqual(logic.pausedTimer(from: snap(.paused), to: .idle), .cancel)
        XCTAssertEqual(logic.pausedTimer(from: snap(.playing), to: snap(.playing)), .keep)
        XCTAssertEqual(logic.pausedRetractDelay, 20)
    }

    func testAfterAnIdleRetractOnlyResumeOrANewTrackBringItBack() {
        let logic = NowPlayingActivityLogic.self
        XCTAssertEqual(logic.effectsAfterIdleRetract(from: snap(.paused), to: snap(.playing)), [.activate])
        XCTAssertEqual(logic.effectsAfterIdleRetract(from: snap(.paused, "a"), to: snap(.paused, "b")), [.activate])
        XCTAssertEqual(logic.effectsAfterIdleRetract(from: snap(.paused), to: snap(.paused)), [])
        XCTAssertEqual(logic.effectsAfterIdleRetract(from: snap(.paused), to: .idle), [])
    }

    func testSnapshotIgnoresPositionAndArtwork() {
        let one = NowPlayingState(title: "T", artist: "A", elapsed: 3, isPlaying: true, artworkData: Data([1]))
        let two = NowPlayingState(title: "T", artist: "A", elapsed: 90, isPlaying: true, artworkData: Data([2]))
        XCTAssertEqual(NowPlayingSnapshot(one), NowPlayingSnapshot(two))
    }

    func testPeekPayloadCarriesDurationAndIsRecognisable() {
        let peek = PeekContent.nowPlaying(trackIdentity: "x")
        XCTAssertTrue(peek.isNowPlaying)
        XCTAssertEqual(peek.duration, NowPlayingActivityLogic.peekDuration)
        XCTAssertEqual(NowPlayingActivityLogic.peekDuration, 3.0)
        XCTAssertFalse(PeekContent(id: "demo").isNowPlaying)
        XCTAssertNotEqual(PeekContent.nowPlaying(trackIdentity: "x"), PeekContent.nowPlaying(trackIdentity: "y"))
    }
}

// MARK: - State machine priority with a resting activity

final class NowPlayingStateMachinePriorityTests: XCTestCase {

    private let music = ActivityID.nowPlaying
    private let timer = ActivityID(raw: "timer")
    private let rest = NotchState.activity(ActivityID.nowPlaying)
    private let peek = PeekContent.nowPlaying(trackIdentity: "t")

    private func next(_ state: NotchState, _ event: NotchEvent, pinned: Bool = false,
                      resting: ActivityID? = ActivityID.nowPlaying) -> NotchTransition {
        NotchStateMachine.transition(from: state, on: event, pinned: pinned, resting: resting)
    }

    func testRestingActivityNeverTimesOut() {
        XCTAssertNil(next(.collapsed, .activityPosted(music)).autoDismissAfter)
        XCTAssertEqual(next(rest, .timeout(.activity)).next, rest)
    }

    func testOtherActivitiesStillTimeOutAndReturnToTheMusic() {
        let posted = next(rest, .activityPosted(timer))
        XCTAssertEqual(posted.next, .activity(timer))
        XCTAssertEqual(posted.autoDismissAfter, TransientDurations.standard.activity)
        XCTAssertEqual(next(.activity(timer), .timeout(.activity)).next, rest)
    }

    func testPeekPlaysOverTheRestingActivityForItsOwnDuration() {
        let result = next(rest, .peekPosted(peek))
        XCTAssertEqual(result.next, .peek(peek))
        XCTAssertEqual(result.autoDismissAfter, 3.0)
    }

    func testPeekDoesNotInterruptAnOtherwiseUnrelatedActivityOrNonRestingState() {
        XCTAssertEqual(next(.activity(timer), .peekPosted(peek)).next, .activity(timer))
        XCTAssertEqual(next(rest, .peekPosted(peek), resting: nil).next, rest)
    }

    func testPeekTimeoutReturnsToTheMusicNotCollapsed() {
        XCTAssertEqual(next(.peek(peek), .timeout(.peek)).next, rest)
        XCTAssertEqual(next(.peek(peek), .timeout(.peek), resting: nil).next, .collapsed)
    }

    func testHudOutranksTheMusicAndReturnsToIt() {
        XCTAssertEqual(next(rest, .hudEvent(.volume)).next, .hud(.volume))
        XCTAssertEqual(next(.hud(.volume), .timeout(.hud)).next, rest)
        XCTAssertEqual(next(.peek(peek), .hudEvent(.volume)).next, .hud(.volume))
        // The music activity and its peek cannot displace a hud.
        XCTAssertEqual(next(.hud(.volume), .activityPosted(music)).next, .hud(.volume))
        XCTAssertEqual(next(.hud(.volume), .peekPosted(peek)).next, .hud(.volume))
    }

    func testExpandedOutranksMusicAndClosingLandsOnIt() {
        XCTAssertEqual(next(.expanded, .activityPosted(music)).next, .expanded)
        XCTAssertEqual(next(.expanded, .peekPosted(peek)).next, .expanded)
        XCTAssertEqual(next(.expanded, .escape).next, rest)
        XCTAssertEqual(next(.expanded, .hoverExit).next, rest)
        XCTAssertEqual(next(.expanded, .clickAway).next, rest)
        XCTAssertEqual(next(.expanded, .swipe(.up)).next, rest)
        XCTAssertEqual(next(.expanded, .hoverExit, pinned: true).next, .expanded)
    }

    func testRestingActivityCannotBeEscapedOrSwipedAwayButCanBeOpened() {
        XCTAssertEqual(next(rest, .escape).next, rest)
        XCTAssertEqual(next(rest, .swipe(.up)).next, rest)
        XCTAssertEqual(next(rest, .tap).next, .expanded)
        XCTAssertEqual(next(rest, .hoverEnter).next, .expanded)
    }

    func testDismissingTheRestingActivityCollapses() {
        XCTAssertEqual(next(rest, .activityDismissed(music), resting: music).next, .collapsed)
    }

    func testWithoutAnActivityNothingChanges() {
        // Default behaviour (no resting activity) is exactly the v0.4 table.
        XCTAssertEqual(next(.expanded, .escape, resting: nil).next, .collapsed)
        XCTAssertEqual(next(.peek(PeekContent(id: "p")), .timeout(.peek), resting: nil).next, .collapsed)
        XCTAssertEqual(next(.activity(timer), .swipe(.up), resting: nil).next, .collapsed)
        XCTAssertEqual(
            next(.collapsed, .peekPosted(PeekContent(id: "p")), resting: nil).autoDismissAfter,
            TransientDurations.standard.peek
        )
    }
}

// MARK: - View model timing with a resting activity

@MainActor
final class NowPlayingViewModelTimingTests: XCTestCase {

    private func makeViewModel() -> NotchViewModel {
        NotchViewModel(durations: TransientDurations(peek: 0.2, hud: 0.2, activity: 0.2))
    }

    private func sleep(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    func testRestingActivityStaysPastTheActivityTimeout() async {
        let viewModel = makeViewModel()
        viewModel.setRestingActivity(.nowPlaying)
        viewModel.handle(.activityPosted(.nowPlaying))
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
        XCTAssertFalse(viewModel.hasPendingAutoDismiss)
        await sleep(0.5)
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
    }

    func testPeekReturnsToTheActivityAfterItsDuration() async {
        let viewModel = makeViewModel()
        viewModel.setRestingActivity(.nowPlaying)
        viewModel.handle(.activityPosted(.nowPlaying))
        let peek = PeekContent(id: "nowplaying:t", duration: 0.25)
        viewModel.handle(.peekPosted(peek))
        XCTAssertEqual(viewModel.state, .peek(peek))
        XCTAssertTrue(viewModel.hasPendingAutoDismiss)
        await sleep(0.1)
        XCTAssertEqual(viewModel.state, .peek(peek), "must outlive the 0.2 s default")
        await sleep(0.4)
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
        XCTAssertFalse(viewModel.hasPendingAutoDismiss, "no stray timer may dismiss the music")
        await sleep(0.4)
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
    }

    func testASecondPeekRestartsTheTimer() async throws {
        let viewModel = makeViewModel()
        viewModel.setRestingActivity(.nowPlaying)
        viewModel.handle(.activityPosted(.nowPlaying))
        let firstAt = Date()
        viewModel.handle(.peekPosted(PeekContent(id: "nowplaying:a", duration: 0.5)))
        await sleep(0.3)
        let second = PeekContent(id: "nowplaying:b", duration: 0.5)
        let secondAt = Date()
        viewModel.handle(.peekPosted(second))
        // Wait until the first peek's own deadline has passed. Sleeps overshoot on a busy
        // runner, so assert only when the second peek is still inside its window.
        await sleep(0.3)
        let now = Date()
        try XCTSkipUnless(now.timeIntervalSince(firstAt) > 0.5 && now.timeIntervalSince(secondAt) < 0.45)
        XCTAssertEqual(viewModel.state, .peek(second), "the first timer must not end the second peek")
        await sleep(0.6)
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
    }

    func testHudOverMusicReturnsToMusic() async {
        let viewModel = makeViewModel()
        viewModel.setRestingActivity(.nowPlaying)
        viewModel.handle(.activityPosted(.nowPlaying))
        viewModel.handle(.hudEvent(.volume))
        XCTAssertEqual(viewModel.state, .hud(.volume))
        await sleep(0.5)
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
    }

    func testExpandedKeepsWorkingAndClosesOntoTheMusic() {
        let viewModel = makeViewModel()
        viewModel.setRestingActivity(.nowPlaying)
        viewModel.handle(.activityPosted(.nowPlaying))
        viewModel.handle(.tap)
        XCTAssertTrue(viewModel.isExpanded)
        viewModel.handle(.peekPosted(.nowPlaying(trackIdentity: "t"))) // ignored while open
        XCTAssertTrue(viewModel.isExpanded)
        viewModel.handle(.escape)
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
    }

    func testClearingTheRestingActivityAndDismissingRetracts() {
        let viewModel = makeViewModel()
        viewModel.setRestingActivity(.nowPlaying)
        viewModel.handle(.activityPosted(.nowPlaying))
        viewModel.setRestingActivity(nil)
        viewModel.handle(.activityDismissed(.nowPlaying))
        XCTAssertEqual(viewModel.state, .collapsed)
    }

    func testStaleTimeoutCannotArmADismissalOfTheMusic() async {
        let viewModel = makeViewModel()
        viewModel.setRestingActivity(.nowPlaying)
        viewModel.handle(.activityPosted(.nowPlaying))
        viewModel.handle(.timeout(.peek)) // a timer from a peek that is long gone
        XCTAssertFalse(viewModel.hasPendingAutoDismiss)
        await sleep(0.4)
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
    }

    func testPeekMotionRolesStayOnTheTransientSprings() {
        let activity = NotchState.activity(.nowPlaying)
        let peek = NotchState.peek(.nowPlaying(trackIdentity: "t"))
        XCTAssertEqual(NotchMotion.role(from: .collapsed, to: activity), .widen)
        XCTAssertEqual(NotchMotion.role(from: activity, to: peek), .widen)
        XCTAssertEqual(NotchMotion.role(from: peek, to: activity), .widen)
        XCTAssertEqual(NotchMotion.role(from: activity, to: .collapsed), .retract)
        XCTAssertEqual(NotchMotion.role(from: .expanded, to: activity), .close)
    }
}
