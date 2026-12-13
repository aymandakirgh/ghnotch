@testable import gh_notch
import XCTest

private final class FakeScriptRunner: AppleScriptRunning {
    var outcomes: [AppleScriptOutcome]
    private(set) var sources: [String] = []

    init(_ outcomes: [AppleScriptOutcome]) {
        self.outcomes = outcomes
    }

    func run(_ source: String) async -> AppleScriptOutcome {
        sources.append(source)
        return outcomes.isEmpty ? .timedOut : outcomes.removeFirst()
    }
}

private final class FakeArtworkFetcher: ArtworkFetching {
    var data: Data?
    private(set) var requested: [URL] = []

    init(data: Data? = Data([1, 2, 3])) {
        self.data = data
    }

    func data(for url: URL) async -> Data? {
        requested.append(url)
        return data
    }
}

final class SpotifyScriptLogicTests: XCTestCase {

    private let sep = SpotifyScriptLogic.separator

    private func output(state: String = "playing", duration: String = "215000", position: String = "42.5",
                        art: String = "https://i.scdn.co/image/abc") -> String {
        [state, "Title", "Artist", "Album", duration, position, art].joined(separator: sep)
    }

    func testParsesATrack() {
        guard case .track(let snapshot) = SpotifyScriptLogic.parse(output()) else {
            return XCTFail("expected a track")
        }
        XCTAssertEqual(snapshot.title, "Title")
        XCTAssertEqual(snapshot.artist, "Artist")
        XCTAssertEqual(snapshot.album, "Album")
        XCTAssertEqual(snapshot.duration, 215, accuracy: 0.001)
        XCTAssertEqual(snapshot.position, 42.5, accuracy: 0.001)
        XCTAssertTrue(snapshot.isPlaying)
        XCTAssertEqual(snapshot.artworkURL?.absoluteString, "https://i.scdn.co/image/abc")
    }

    func testPausedAndDecimalCommaAreHandled() {
        guard case .track(let snapshot) = SpotifyScriptLogic.parse(output(state: "paused", position: "7,25")) else {
            return XCTFail("expected a track")
        }
        XCTAssertFalse(snapshot.isPlaying)
        XCTAssertEqual(snapshot.position, 7.25, accuracy: 0.001)
    }

    func testNotRunningAndStopped() {
        XCTAssertEqual(SpotifyScriptLogic.parse("notrunning\n"), .notRunning)
        XCTAssertEqual(SpotifyScriptLogic.parse("stopped"), .stopped)
    }

    func testMalformedOutput() {
        XCTAssertEqual(SpotifyScriptLogic.parse(""), .malformed)
        XCTAssertEqual(SpotifyScriptLogic.parse("playing"), .malformed)
        XCTAssertEqual(SpotifyScriptLogic.parse(output(state: "buffering")), .malformed)
        XCTAssertEqual(SpotifyScriptLogic.parse(output(duration: "abc")), .malformed)
        XCTAssertEqual(SpotifyScriptLogic.parse(["playing", "a", "b"].joined(separator: sep)), .malformed)
    }

    func testOnlyHTTPSArtworkIsAccepted() {
        XCTAssertNotNil(SpotifyScriptLogic.artworkURL("https://i.scdn.co/image/x"))
        XCTAssertNil(SpotifyScriptLogic.artworkURL("http://i.scdn.co/image/x"))
        XCTAssertNil(SpotifyScriptLogic.artworkURL("file:///etc/passwd"))
        XCTAssertNil(SpotifyScriptLogic.artworkURL(""))
        XCTAssertNil(SpotifyScriptLogic.artworkURL("missing value"))
    }

    func testCommandScripts() {
        XCTAssertEqual(SpotifyScriptLogic.script(for: .togglePlayPause), "tell application \"Spotify\" to playpause")
        XCTAssertEqual(SpotifyScriptLogic.script(for: .next), "tell application \"Spotify\" to next track")
        XCTAssertEqual(SpotifyScriptLogic.script(for: .previous), "tell application \"Spotify\" to previous track")
        XCTAssertEqual(SpotifyScriptLogic.seekScript(seconds: 12.345),
                       "tell application \"Spotify\" to set player position to 12.35")
        XCTAssertEqual(SpotifyScriptLogic.seekScript(seconds: -1),
                       "tell application \"Spotify\" to set player position to 0.00")
    }

    func testPollScriptNeverLaunchesSpotify() {
        XCTAssertTrue(SpotifyScriptLogic.pollScript.hasPrefix("if application \"Spotify\" is not running"))
    }

    func testShouldEmitOnlyOnRealChanges() {
        let t0 = Date(timeIntervalSince1970: 0)
        let base = NowPlayingState(title: "A", artist: "B", elapsed: 10, duration: 100, isPlaying: true)
        var steady = base
        steady.elapsed = 12
        XCTAssertTrue(SpotifyScriptLogic.shouldEmit(previous: nil, previousAt: t0, next: base, now: t0))
        XCTAssertFalse(SpotifyScriptLogic.shouldEmit(
            previous: base, previousAt: t0, next: steady, now: t0.addingTimeInterval(2)))
        var seeked = base
        seeked.elapsed = 80
        XCTAssertTrue(SpotifyScriptLogic.shouldEmit(
            previous: base, previousAt: t0, next: seeked, now: t0.addingTimeInterval(2)))
        var paused = steady
        paused.isPlaying = false
        XCTAssertTrue(SpotifyScriptLogic.shouldEmit(
            previous: base, previousAt: t0, next: paused, now: t0.addingTimeInterval(2)))
        var changed = steady
        changed.title = "Other"
        XCTAssertTrue(SpotifyScriptLogic.shouldEmit(
            previous: base, previousAt: t0, next: changed, now: t0.addingTimeInterval(2)))
    }
}

final class SpotifyScriptNowPlayingSourceTests: XCTestCase {

    private let sep = SpotifyScriptLogic.separator

    private func trackOutput(title: String = "Title", position: String = "5") -> String {
        ["playing", title, "Artist", "Album", "200000", position, "https://i.scdn.co/image/abc"]
            .joined(separator: sep)
    }

    private func makeSource(
        _ runner: FakeScriptRunner,
        artwork: FakeArtworkFetcher = FakeArtworkFetcher(),
        enabled: @escaping () -> Bool = { true },
        pollsAllowed: Int = 1
    ) -> SpotifyScriptNowPlayingSource {
        var remaining = pollsAllowed
        return SpotifyScriptNowPlayingSource(
            runner: runner,
            artwork: artwork,
            isEnabled: { enabled() && remaining > 0 },
            sleep: { _ in remaining -= 1 }
        )
    }

    func testProbeDoesNotRunAnyScript() async {
        let runner = FakeScriptRunner([])
        let on = makeSource(runner, enabled: { true })
        let off = makeSource(runner, enabled: { false })
        let onResult = await on.probe()
        let offResult = await off.probe()
        XCTAssertTrue(onResult)
        XCTAssertFalse(offResult)
        XCTAssertTrue(runner.sources.isEmpty)
    }

    func testDisabledSourceNeverPolls() async {
        let runner = FakeScriptRunner([.output(trackOutput())])
        let source = makeSource(runner, enabled: { false })
        var states: [NowPlayingState] = []
        for await state in source.updates { states.append(state) }
        XCTAssertTrue(states.isEmpty)
        XCTAssertTrue(runner.sources.isEmpty)
    }

    func testPollEmitsTrackWithFetchedArtwork() async {
        let runner = FakeScriptRunner([.output(trackOutput())])
        let artwork = FakeArtworkFetcher(data: Data([9, 9]))
        let source = makeSource(runner, artwork: artwork)
        var states: [NowPlayingState] = []
        for await state in source.updates { states.append(state) }
        XCTAssertEqual(states.count, 1)
        XCTAssertEqual(states.first?.title, "Title")
        XCTAssertEqual(states.first?.bundleID, "com.spotify.client")
        XCTAssertEqual(states.first?.artworkData, Data([9, 9]))
        XCTAssertEqual(artwork.requested.map(\.absoluteString), ["https://i.scdn.co/image/abc"])
    }

    func testArtworkIsFetchedOncePerURL() async {
        let runner = FakeScriptRunner([.output(trackOutput()), .output(trackOutput(position: "7"))])
        let artwork = FakeArtworkFetcher()
        let source = makeSource(runner, artwork: artwork, pollsAllowed: 2)
        for await _ in source.updates {}
        XCTAssertEqual(artwork.requested.count, 1)
    }

    func testNotRunningPublishesIdle() async {
        let runner = FakeScriptRunner([.output("notrunning")])
        let source = makeSource(runner)
        var states: [NowPlayingState] = []
        for await state in source.updates { states.append(state) }
        XCTAssertEqual(states, [.idle])
    }

    func testDeniedAutomationStopsPollingAndFailsTheProbe() async {
        let runner = FakeScriptRunner([.failed(AppleScriptOutcome.notAuthorized), .output(trackOutput())])
        let source = makeSource(runner, pollsAllowed: 5)
        var states: [NowPlayingState] = []
        for await state in source.updates { states.append(state) }
        XCTAssertTrue(states.isEmpty)
        XCTAssertEqual(source.failure, .automationDenied)
        XCTAssertEqual(runner.sources.count, 1)
        let probe = await source.probe()
        XCTAssertFalse(probe)
    }

    func testTimeoutAndMalformedOutputPublishNothing() async {
        let runner = FakeScriptRunner([.timedOut, .output("garbage")])
        let source = makeSource(runner, pollsAllowed: 2)
        var states: [NowPlayingState] = []
        for await state in source.updates { states.append(state) }
        XCTAssertTrue(states.isEmpty)
        XCTAssertNil(source.failure)
    }

    func testCommandsRunOnlyWhenEnabled() async {
        let runner = FakeScriptRunner([.output(""), .output("")])
        let on = makeSource(runner, enabled: { true })
        await on.send(.next)
        await on.seek(to: 30)
        let off = makeSource(runner, enabled: { false })
        await off.send(.next)
        XCTAssertEqual(runner.sources, [
            "tell application \"Spotify\" to next track",
            "tell application \"Spotify\" to set player position to 30.00"
        ])
    }
}

final class ArtworkHostAllowListTests: XCTestCase {
    func testOnlyHttpsOnSpotifyImageHostIsFetched() {
        func allowed(_ text: String) -> Bool { URL(string: text).map(URLSessionArtworkFetcher.isAllowed) ?? false }
        XCTAssertTrue(allowed("https://i.scdn.co/image/abc"))
        XCTAssertFalse(allowed("http://i.scdn.co/image/abc"))
        XCTAssertFalse(allowed("https://evil.example/image/abc"))
        XCTAssertFalse(allowed("https://i.scdn.co.evil.example/image/abc"))
        XCTAssertFalse(allowed("file:///etc/passwd"))
    }
}
