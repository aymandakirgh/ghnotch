import AppKit
@testable import gh_notch
import XCTest

/// Time the test controls: the coordinator's idle timer fires only when the test says so.
private final class FakeClock {
    struct Entry {
        let delay: TimeInterval
        let action: @MainActor () -> Void
        var cancelled = false
    }

    private(set) var pending: [Entry] = []
    var scheduled: Int { pending.count }
    var live: Int { pending.filter { !$0.cancelled }.count }

    lazy var scheduler: NowPlayingActivityCoordinator.IdleScheduler = { [unowned self] delay, action in
        let index = self.pending.count
        self.pending.append(Entry(delay: delay, action: action))
        return { self.pending[index].cancelled = true }
    }

    @MainActor func fireLatest() {
        guard let last = pending.last, !last.cancelled else { return }
        last.action()
    }
}

/// A paused session lets go of the island after `pausedRetractDelay`. Time is a fake
/// scheduler the test fires by hand.
@MainActor
final class NowPlayingIdleRetractTests: XCTestCase {

    private func makeViewModel() -> NotchViewModel {
        NotchViewModel(durations: TransientDurations(peek: 0.2, hud: 0.2, activity: 0.2))
    }

    private struct Rig {
        let source: DrivenSource
        let store: NowPlayingStore
        let viewModel: NotchViewModel
        let coordinator: NowPlayingActivityCoordinator
    }

    private func playing(_ title: String, isPlaying: Bool = true) -> NowPlayingState {
        NowPlayingState(title: title, artist: "A", duration: 200, isPlaying: isPlaying)
    }

    private func idleRig(_ clock: FakeClock) async -> Rig {
        let source = DrivenSource()
        let store = NowPlayingStore(sources: [.adapter: source], osVersion: (27, 2))
        let viewModel = makeViewModel()
        let coordinator = NowPlayingActivityCoordinator(store: store, scheduler: clock.scheduler) { [viewModel] }
        coordinator.start()
        await store.start()
        await waitUntil { source.subscriptions == 1 }
        return Rig(source: source, store: store, viewModel: viewModel, coordinator: coordinator)
    }

    func testPausedSessionRetractsAfterTheDelayAndResumeWidensAgain() async {
        let clock = FakeClock()
        let up = await idleRig(clock)
        let (source, store, viewModel, coordinator) = (up.source, up.store, up.viewModel, up.coordinator)
        source.emit(playing("One"))
        await waitUntil { viewModel.state == .activity(.nowPlaying) }
        XCTAssertEqual(clock.scheduled, 0, "playing never arms the idle timer")

        source.emit(playing("One", isPlaying: false))
        await waitUntil { clock.scheduled == 1 }
        XCTAssertEqual(clock.pending.first?.delay, NowPlayingActivityLogic.pausedRetractDelay)
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying), "still on screen before the delay")

        clock.fireLatest()
        XCTAssertEqual(viewModel.state, .collapsed)
        XCTAssertNil(viewModel.restingActivity)

        source.emit(playing("One", isPlaying: false))
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(viewModel.state, .collapsed, "a repeat of the paused state does not bring it back")

        source.emit(playing("One"))
        await waitUntil { viewModel.state == .activity(.nowPlaying) }
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying), "resume widens")
        XCTAssertEqual(viewModel.restingActivity, .nowPlaying)
        coordinator.stop()
        store.stop()
    }

    func testResumeBeforeTheDelayCancelsTheTimer() async {
        let clock = FakeClock()
        let up = await idleRig(clock)
        let (source, store, viewModel, coordinator) = (up.source, up.store, up.viewModel, up.coordinator)
        source.emit(playing("One", isPlaying: false))
        await waitUntil { clock.scheduled == 1 }
        source.emit(playing("One"))
        await waitUntil { clock.live == 0 }
        XCTAssertEqual(clock.live, 0)
        clock.fireLatest()
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying), "a cancelled timer cannot retract")
        coordinator.stop()
        store.stop()
    }

    func testANewTrackWhileRetractedBringsTheIslandBack() async {
        let clock = FakeClock()
        let up = await idleRig(clock)
        let (source, store, viewModel, coordinator) = (up.source, up.store, up.viewModel, up.coordinator)
        source.emit(playing("One", isPlaying: false))
        await waitUntil { clock.scheduled == 1 }
        clock.fireLatest()
        XCTAssertEqual(viewModel.state, .collapsed)

        source.emit(playing("Two", isPlaying: false))
        await waitUntil { viewModel.state == .activity(.nowPlaying) }
        XCTAssertEqual(viewModel.state, .activity(.nowPlaying))
        await waitUntil { clock.scheduled == 2 }
        XCTAssertEqual(clock.scheduled, 2, "the paused new track gets its own 20 s")
        coordinator.stop()
        store.stop()
    }

    func testResyncStaysRetractedWhileIdleRetracted() async {
        let clock = FakeClock()
        let up = await idleRig(clock)
        let (source, store, viewModel, coordinator) = (up.source, up.store, up.viewModel, up.coordinator)
        source.emit(playing("One", isPlaying: false))
        await waitUntil { clock.scheduled == 1 }
        clock.fireLatest()
        coordinator.resync()
        XCTAssertEqual(viewModel.state, .collapsed)
        XCTAssertNil(viewModel.restingActivity)
        coordinator.stop()
        store.stop()
    }
}
