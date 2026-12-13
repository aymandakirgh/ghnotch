import AppKit
@testable import gh_notch
import XCTest

/// A decoder that finishes only when the test says so, to force the order results arrive in.
/// A release that lands before the decode has started opens the gate in advance: without that,
/// the decode would wait forever and `artworkSettled()` hung CI for three hours.
private final class GatedDecoder: ArtworkDecoding, @unchecked Sendable {
    private let lock = NSLock()
    private var gates: [UInt8: CheckedContinuation<Void, Never>] = [:]
    private var opened: Set<UInt8> = []
    private var started: [UInt8] = []
    private var onMainThread: [Bool] = []

    func decode(_ data: Data) async -> DecodedArtwork {
        let id = data.first ?? 0
        lock.withLock {
            started.append(id)
            onMainThread.append(Thread.isMainThread)
        }
        await withCheckedContinuation { continuation in
            let openAlready = lock.withLock { () -> Bool in
                if opened.remove(id) != nil { return true }
                gates[id] = continuation
                return false
            }
            if openAlready { continuation.resume() }
        }
        return DecodedArtwork(image: nil, accent: ArtworkRGB(red: Double(id) / 255, green: 0, blue: 0))
    }

    var startedIDs: [UInt8] { lock.withLock { started } }
    var ranOnMain: Bool { lock.withLock { onMainThread.contains(true) } }

    func isWaiting(_ id: UInt8) -> Bool { lock.withLock { gates[id] != nil } }

    func release(_ id: UInt8) {
        let gate = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            if let gate = gates.removeValue(forKey: id) { return gate }
            opened.insert(id)
            return nil
        }
        gate?.resume()
    }
}

private func state(art: UInt8?, title: String = "Song") -> NowPlayingState {
    NowPlayingState(
        title: title, artist: "Artist", isPlaying: true,
        artworkData: art.map { Data([$0, 1, 2, 3]) }
    )
}

@MainActor
final class ArtworkDecoderTests: XCTestCase {

    func testNewCoverIsDecodedOffTheMainActorAndAppliedAfterwards() async {
        let decoder = GatedDecoder()
        let store = NowPlayingStore(sources: [:], artworkDecoder: decoder)
        store.apply(state(art: 1))
        XCTAssertNil(store.accent, "apply must not wait for the decode")
        await waitUntil { decoder.isWaiting(1) }
        decoder.release(1)
        await store.artworkSettled()
        XCTAssertEqual(store.accent, ArtworkRGB(red: 1.0 / 255, green: 0, blue: 0))
    }

    func testAStaleResultIsDroppedWhenTheTrackChangedMeanwhile() async {
        let decoder = GatedDecoder()
        let store = NowPlayingStore(sources: [:], artworkDecoder: decoder)
        store.apply(state(art: 1, title: "First"))
        await waitUntil { decoder.isWaiting(1) }
        store.apply(state(art: 2, title: "Second"))
        await waitUntil { decoder.isWaiting(2) }
        // The first cover finishes last: it must not overwrite the second.
        decoder.release(2)
        await waitUntil { store.accent != nil }
        decoder.release(1)
        try? await Task.sleep(nanoseconds: 50_000_000)
        await store.artworkSettled()
        XCTAssertEqual(store.accent, ArtworkRGB(red: 2.0 / 255, green: 0, blue: 0))
    }

    func testResultsArrivingOutOfOrderStillLandOnTheLatestCover() async {
        let decoder = GatedDecoder()
        let store = NowPlayingStore(sources: [:], artworkDecoder: decoder)
        store.apply(state(art: 1))
        await waitUntil { decoder.isWaiting(1) }
        store.apply(state(art: 2))
        await waitUntil { decoder.isWaiting(2) }
        decoder.release(1) // the older one first
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(store.accent, "the superseded cover must not show, even for a moment")
        decoder.release(2)
        await waitUntil { store.accent != nil }
        XCTAssertEqual(store.accent, ArtworkRGB(red: 2.0 / 255, green: 0, blue: 0))
    }

    func testTheOldCoverIsClearedAtOnceSoTheNewTitleNeverWearsIt() async {
        let decoder = GatedDecoder()
        let store = NowPlayingStore(sources: [:], artworkDecoder: decoder)
        store.apply(state(art: 1))
        await waitUntil { decoder.isWaiting(1) }
        decoder.release(1)
        await store.artworkSettled()
        XCTAssertNotNil(store.accent)
        store.apply(state(art: 2, title: "Next"))
        XCTAssertNil(store.accent)
        await waitUntil { decoder.isWaiting(2) }
        decoder.release(2)
        await store.artworkSettled()
    }

    func testAStateWithoutArtworkClearsItAndCancelsAPendingDecode() async {
        let decoder = GatedDecoder()
        let store = NowPlayingStore(sources: [:], artworkDecoder: decoder)
        store.apply(state(art: 1))
        await waitUntil { decoder.isWaiting(1) }
        store.apply(state(art: nil))
        decoder.release(1)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(store.accent)
        XCTAssertNil(store.artwork)
    }

    func testAnUnchangedPayloadIsNotDecodedAgain() async {
        let decoder = GatedDecoder()
        let store = NowPlayingStore(sources: [:], artworkDecoder: decoder)
        store.apply(state(art: 1))
        await waitUntil { decoder.isWaiting(1) }
        var progressed = state(art: 1)
        progressed.elapsed = 30
        store.apply(progressed)
        decoder.release(1)
        await store.artworkSettled()
        XCTAssertEqual(decoder.startedIDs, [1])
    }

    func testTheDecodeDoesNotRunOnTheMainThread() async {
        let decoder = GatedDecoder()
        let store = NowPlayingStore(sources: [:], artworkDecoder: decoder)
        store.apply(state(art: 1))
        await waitUntil { decoder.isWaiting(1) }
        XCTAssertFalse(decoder.ranOnMain)
        decoder.release(1)
        await store.artworkSettled()
    }

    // MARK: - CachedArtworkDecoder

    func testCachedDecoderDecodesEachDistinctPayloadOnce() async {
        let decoder = CachedArtworkDecoder(work: { _ in DecodedArtwork(image: nil, accent: .white) })
        let first = Data([1, 2, 3])
        _ = await decoder.decode(first)
        _ = await decoder.decode(Data([1, 2, 3])) // equal bytes, different value
        XCTAssertEqual(decoder.decodeCount, 1)
        _ = await decoder.decode(Data([9, 9]))
        XCTAssertEqual(decoder.decodeCount, 2)
        _ = await decoder.decode(first)
        XCTAssertEqual(decoder.decodeCount, 2, "an earlier cover coming back is a cache hit")
    }

    func testCachedDecoderEvictsTheOldestBeyondItsCapacity() async {
        let decoder = CachedArtworkDecoder(work: { _ in DecodedArtwork(image: nil, accent: .white) })
        let covers = (0..<(CachedArtworkDecoder.capacity + 1)).map { Data([UInt8($0), 7]) }
        for cover in covers { _ = await decoder.decode(cover) }
        XCTAssertEqual(decoder.decodeCount, covers.count)
        _ = await decoder.decode(covers[0])
        XCTAssertEqual(decoder.decodeCount, covers.count + 1, "the oldest was evicted")
        _ = await decoder.decode(covers[covers.count - 1])
        XCTAssertEqual(decoder.decodeCount, covers.count + 1, "the newest is still cached")
    }

    func testCachedDecoderDoesTheWorkOffTheMainThread() async {
        let flag = ThreadFlag()
        let decoder = CachedArtworkDecoder(work: { _ in
            flag.record(Thread.isMainThread)
            return DecodedArtwork(image: nil, accent: nil)
        })
        _ = await decoder.decode(Data([4, 4]))
        XCTAssertEqual(flag.values, [false])
    }
}

private final class ThreadFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Bool] = []
    func record(_ value: Bool) { lock.withLock { recorded.append(value) } }
    var values: [Bool] { lock.withLock { recorded } }
}
