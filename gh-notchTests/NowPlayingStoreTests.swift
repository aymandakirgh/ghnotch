@testable import gh_notch
import XCTest

private final class FakeControllableSource: NowPlayingControllableSource {
    let probeResult: Bool
    let scripted: [NowPlayingState]
    /// `true`: the stream stays open after the scripted states, like a live source.
    let staysOpen: Bool
    private(set) var probeCount = 0
    private(set) var subscribeCount = 0
    private(set) var commands: [NowPlayingCommand] = []
    private(set) var seeks: [TimeInterval] = []

    init(probe: Bool = true, states: [NowPlayingState] = [], staysOpen: Bool = false) {
        self.probeResult = probe
        self.scripted = states
        self.staysOpen = staysOpen
    }

    var updates: AsyncStream<NowPlayingState> {
        subscribeCount += 1
        let states = scripted
        let open = staysOpen
        return AsyncStream { continuation in
            for state in states { continuation.yield(state) }
            if !open { continuation.finish() }
        }
    }

    func probe() async -> Bool {
        probeCount += 1
        return probeResult
    }

    func send(_ command: NowPlayingCommand) async { commands.append(command) }
    func seek(to seconds: TimeInterval) async { seeks.append(seconds) }
}

@MainActor
final class NowPlayingStoreTests: XCTestCase {

    private let sonata = NowPlayingState(title: "Sonata", artist: "Ludwig", elapsed: 10, duration: 100,
                                         isPlaying: true, bundleID: "com.spotify.client")

    private func waitUntil(_ condition: @escaping () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: selection

    func testPrefersTheAdapterWhenItProbesOK() async {
        let adapter = FakeControllableSource(states: [sonata], staysOpen: true)
        let script = FakeControllableSource()
        let store = NowPlayingStore(sources: [.adapter: adapter, .appleScript: script], osVersion: (27, 2))
        await store.start()
        await waitUntil { store.state.title == "Sonata" }
        XCTAssertEqual(store.activeBackend, .adapter)
        XCTAssertEqual(store.state.title, "Sonata")
        XCTAssertEqual(script.probeCount, 0)
        store.stop()
    }

    func testFallsBackToAppleScriptWhenTheAdapterProbeFails() async {
        let adapter = FakeControllableSource(probe: false)
        let script = FakeControllableSource(states: [sonata], staysOpen: true)
        let store = NowPlayingStore(sources: [.adapter: adapter, .appleScript: script], osVersion: (27, 2))
        await store.start()
        await waitUntil { store.state.title == "Sonata" }
        XCTAssertEqual(store.activeBackend, .appleScript)
        XCTAssertEqual(adapter.subscribeCount, 0)
        store.stop()
    }

    func testNothingUsableReportsUnavailable() async {
        let store = NowPlayingStore(
            sources: [
                .adapter: FakeControllableSource(probe: false),
                .appleScript: FakeControllableSource(probe: false)
            ],
            osVersion: (27, 2)
        )
        await store.start()
        XCTAssertNil(store.activeBackend)
        XCTAssertFalse(store.isAvailable)
        XCTAssertEqual(store.state, .idle)
    }

    func testDirectMediaRemoteIsSkippedOnMacOS154AndLater() async {
        let direct = FakeControllableSource(states: [sonata], staysOpen: true)
        let store = NowPlayingStore(sources: [.directMediaRemote: direct], osVersion: (15, 4))
        await store.start()
        XCTAssertNil(store.activeBackend)
        XCTAssertEqual(direct.probeCount, 0)
        let older = NowPlayingStore(sources: [.directMediaRemote: direct], osVersion: (15, 3))
        await older.start()
        XCTAssertEqual(older.activeBackend, .directMediaRemote)
        older.stop()
    }

    func testAnEndedAdapterStreamDropsToTheFallbackAndIsNotRelaunched() async {
        let adapter = FakeControllableSource(states: [sonata], staysOpen: false)
        let script = FakeControllableSource(states: [], staysOpen: true)
        let store = NowPlayingStore(sources: [.adapter: adapter, .appleScript: script], osVersion: (27, 2))
        await store.start()
        await waitUntil { store.activeBackend == .appleScript }
        XCTAssertEqual(store.activeBackend, .appleScript)
        XCTAssertEqual(adapter.subscribeCount, 1)
        XCTAssertEqual(adapter.probeCount, 1)
        store.stop()
    }

    func testStartAgainGivesAFailedBackendAnotherChance() async {
        let adapter = FakeControllableSource(states: [], staysOpen: false)
        let store = NowPlayingStore(sources: [.adapter: adapter], osVersion: (27, 2))
        await store.start()
        await waitUntil { store.activeBackend == nil && adapter.subscribeCount == 1 }
        XCTAssertNil(store.activeBackend)
        await store.start()
        XCTAssertEqual(adapter.probeCount, 2)
        store.stop()
    }

    // MARK: intents

    func testIntentsReachTheActiveSource() async {
        let adapter = FakeControllableSource(states: [sonata], staysOpen: true)
        let store = NowPlayingStore(sources: [.adapter: adapter], osVersion: (27, 2))
        await store.start()
        await waitUntil { store.state.title == "Sonata" }
        await store.perform(.next)
        await store.perform(.togglePlayPause)
        store.seek(to: 250)
        await waitUntil { !adapter.seeks.isEmpty }
        XCTAssertEqual(adapter.commands, [.next, .togglePlayPause])
        XCTAssertEqual(adapter.seeks, [100])
        XCTAssertEqual(store.state.elapsed, 100)
        store.stop()
    }

    func testIntentsAreNoOpsWithoutASource() async {
        let store = NowPlayingStore(sources: [:], osVersion: (27, 2))
        await store.perform(.next)
        store.seek(toFraction: 0.5)
        XCTAssertEqual(store.state, .idle)
    }

    func testSeekTargetClamping() {
        XCTAssertEqual(NowPlayingStore.clampedSeekTarget(-5, duration: 100), 0)
        XCTAssertEqual(NowPlayingStore.clampedSeekTarget(500, duration: 100), 100)
        XCTAssertEqual(NowPlayingStore.clampedSeekTarget(500, duration: 0), 500)
        XCTAssertEqual(NowPlayingStore.clampedSeekTarget(.nan, duration: 100), 0)
    }

    // MARK: derived state

    func testElapsedExtrapolatesFromTheLastUpdate() {
        var clock = Date(timeIntervalSince1970: 1_000)
        let store = NowPlayingStore(sources: [:], osVersion: (27, 2), now: { clock })
        store.apply(sonata)
        clock = clock.addingTimeInterval(5)
        XCTAssertEqual(store.elapsed(at: clock), 15, accuracy: 0.001)
        XCTAssertEqual(store.progress(at: clock), 0.15, accuracy: 0.001)
    }

    func testBarsMoveWhilePlayingAndSettleWhenPaused() {
        let store = NowPlayingStore(sources: [:], osVersion: (27, 2), barCount: 4)
        XCTAssertEqual(store.bars, [0, 0, 0, 0])
        store.apply(sonata)
        for step in 0..<30 { store.advanceVisualizer(at: Date(timeIntervalSinceReferenceDate: Double(step) * 0.05)) }
        XCTAssertEqual(store.bars.count, 4)
        XCTAssertTrue(store.bars.contains { $0 > 0.05 })
        XCTAssertTrue(store.bars.allSatisfy { (0...1).contains($0) })
        var paused = sonata
        paused.isPlaying = false
        store.apply(paused)
        for step in 30..<200 { store.advanceVisualizer(at: Date(timeIntervalSinceReferenceDate: Double(step) * 0.05)) }
        XCTAssertTrue(store.bars.allSatisfy { $0 < 0.01 })
    }
}

final class NowPlayingVisualizerTests: XCTestCase {

    func testTargetsAreZeroWhenNotPlaying() {
        XCTAssertEqual(NowPlayingVisualizer.targets(barCount: 3, phase: 4, isPlaying: false), [0, 0, 0])
    }

    func testTargetsStayInRangeAndAreDeterministic() {
        let first = NowPlayingVisualizer.targets(barCount: 6, phase: 12.3, isPlaying: true)
        XCTAssertEqual(first, NowPlayingVisualizer.targets(barCount: 6, phase: 12.3, isPlaying: true))
        XCTAssertEqual(first.count, 6)
        XCTAssertTrue(first.allSatisfy { (0...1).contains($0) })
        XCTAssertGreaterThan(Set(first).count, 1)
    }

    func testDegenerateInputs() {
        XCTAssertEqual(NowPlayingVisualizer.targets(barCount: 0, phase: 1, isPlaying: true), [])
        XCTAssertEqual(NowPlayingVisualizer.targets(barCount: 2, phase: .nan, isPlaying: true), [0, 0])
    }
}
