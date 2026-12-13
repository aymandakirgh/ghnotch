@testable import gh_notch
import XCTest

final class AdapterStreamLogicTests: XCTestCase {

    private typealias Logic = AdapterStreamLogic

    private func line(diff: Bool, _ payload: [String: Any]) throws -> String {
        let object: [String: Any] = ["type": "data", "diff": diff, "payload": payload]
        let data = try JSONSerialization.data(withJSONObject: object)
        return try XCTUnwrap(String(bytes: data, encoding: .utf8))
    }

    // MARK: line buffer

    func testBufferReturnsOnlyCompleteLines() {
        var buffer = AdapterLineBuffer()
        XCTAssertEqual(buffer.append(Data("{\"a\":1}\n{\"b\"".utf8)), ["{\"a\":1}"])
        XCTAssertEqual(buffer.append(Data(":2}\n".utf8)), ["{\"b\":2}"])
    }

    func testBufferJoinsALineSplitAcrossManyChunks() {
        var buffer = AdapterLineBuffer()
        XCTAssertEqual(buffer.append(Data("{\"ti".utf8)), [])
        XCTAssertEqual(buffer.append(Data("tle\":".utf8)), [])
        XCTAssertEqual(buffer.append(Data("\"x\"}\n".utf8)), ["{\"title\":\"x\"}"])
    }

    func testBufferSkipsBlankLines() {
        var buffer = AdapterLineBuffer()
        XCTAssertEqual(buffer.append(Data("\n  \nabc\n".utf8)), ["abc"])
    }

    func testBufferKeepsMultibyteCharacterSplitAcrossChunks() {
        var buffer = AdapterLineBuffer()
        let bytes = Array("é\n".utf8)
        XCTAssertEqual(buffer.append(Data(bytes.prefix(1))), [])
        XCTAssertEqual(buffer.append(Data(bytes.dropFirst())), ["é"])
    }

    func testBufferDropsAnUnterminatedFloodInsteadOfGrowingForever() {
        var buffer = AdapterLineBuffer()
        let chunk = Data(repeating: 0x41, count: 1024 * 1024)
        for _ in 0..<33 { _ = buffer.append(chunk) }
        XCTAssertEqual(buffer.append(Data("ok\n".utf8)), ["ok"])
    }

    // MARK: parse

    func testParseReadsTypeDiffAndPayload() throws {
        let update = try XCTUnwrap(Logic.parse(line: try line(diff: true, ["title": "A"])))
        XCTAssertTrue(update.isDiff)
        XCTAssertEqual(update.payload["title"] as? String, "A")
    }

    func testParseRejectsGarbageAndForeignMessages() {
        XCTAssertNil(Logic.parse(line: ""))
        XCTAssertNil(Logic.parse(line: "Warning: something on stderr"))
        XCTAssertNil(Logic.parse(line: "{\"type\":\"data\",\"diff\":true,\"payl"))
        XCTAssertNil(Logic.parse(line: "[1,2,3]"))
        XCTAssertNil(Logic.parse(line: "{\"type\":\"error\",\"payload\":{}}"))
        XCTAssertNil(Logic.parse(line: "{\"type\":\"data\"}"))
    }

    // MARK: merge

    func testDiffOverwritesAndKeepsTheRest() throws {
        let previous: [String: Any] = ["title": "A", "artist": "B", "playing": true]
        let update = AdapterUpdate(isDiff: true, payload: ["title": "C"])
        let merged = Logic.merge(previous: previous, update: update)
        XCTAssertEqual(merged["title"] as? String, "C")
        XCTAssertEqual(merged["artist"] as? String, "B")
        XCTAssertEqual(merged["playing"] as? Bool, true)
    }

    func testDiffNullRemovesTheKey() {
        let previous: [String: Any] = ["title": "A", "album": "X"]
        let update = AdapterUpdate(isDiff: true, payload: ["album": NSNull()])
        let merged = Logic.merge(previous: previous, update: update)
        XCTAssertNil(merged["album"])
        XCTAssertEqual(merged["title"] as? String, "A")
    }

    func testNullDecodedFromJSONRemovesTheKey() throws {
        let first = try XCTUnwrap(Logic.parse(line: try line(diff: false, ["title": "A", "album": "X"])))
        let second = try XCTUnwrap(Logic.parse(line: "{\"type\":\"data\",\"diff\":true,\"payload\":{\"album\":null}}"))
        var merged = Logic.merge(previous: [:], update: first)
        merged = Logic.merge(previous: merged, update: second)
        XCTAssertNil(merged["album"])
        XCTAssertEqual(merged["title"] as? String, "A")
    }

    func testFullPayloadReplacesEverythingAndDropsNulls() {
        let previous: [String: Any] = ["title": "A", "artist": "B"]
        let update = AdapterUpdate(isDiff: false, payload: ["title": "N", "album": NSNull()])
        let merged = Logic.merge(previous: previous, update: update)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged["title"] as? String, "N")
    }

    // MARK: state mapping

    private let captured = Date(timeIntervalSince1970: 1_000)

    private func playingPayload(_ extra: [String: Any] = [:]) -> [String: Any] {
        var payload: [String: Any] = [
            "title": "Song", "artist": "Band", "album": "LP",
            "durationMicros": 200_000_000, "elapsedTimeMicros": 30_000_000,
            "timestampEpochMicros": 1_000_000_000, "playing": true,
            "bundleIdentifier": "com.spotify.client"
        ]
        payload.merge(extra) { _, new in new }
        return payload
    }

    func testStateMapsFieldsAndExtrapolatesElapsedWhilePlaying() {
        let state = Logic.state(from: playingPayload(), now: captured.addingTimeInterval(12))
        XCTAssertEqual(state.title, "Song")
        XCTAssertEqual(state.artist, "Band")
        XCTAssertEqual(state.album, "LP")
        XCTAssertEqual(state.duration, 200)
        XCTAssertEqual(state.elapsed, 42, accuracy: 0.001)
        XCTAssertTrue(state.isPlaying)
        XCTAssertEqual(state.bundleID, "com.spotify.client")
    }

    func testPausedHoldsPosition() {
        let state = Logic.state(from: playingPayload(["playing": false]), now: captured.addingTimeInterval(60))
        XCTAssertEqual(state.elapsed, 30, accuracy: 0.001)
        XCTAssertFalse(state.isPlaying)
    }

    func testElapsedClampsToDurationAndIgnoresClockSkew() {
        let late = Logic.state(from: playingPayload(), now: captured.addingTimeInterval(10_000))
        XCTAssertEqual(late.elapsed, 200, accuracy: 0.001)
        let skewed = Logic.state(from: playingPayload(), now: captured.addingTimeInterval(-5))
        XCTAssertEqual(skewed.elapsed, 30, accuracy: 0.001)
    }

    func testSecondsKeysAndISOTimestampAreAcceptedWithoutMicros() {
        let payload: [String: Any] = [
            "title": "S", "duration": 100.0, "elapsedTime": 10.0,
            "timestamp": "2026-12-13T07:29:29Z", "playing": true
        ]
        let stamp = Date(timeIntervalSince1970: 1_797_146_969)
        let state = Logic.state(from: payload, now: stamp.addingTimeInterval(5))
        XCTAssertEqual(state.duration, 100)
        XCTAssertEqual(state.elapsed, 15, accuracy: 0.001)
    }

    func testMissingTimestampDoesNotExtrapolate() {
        var payload = playingPayload()
        payload.removeValue(forKey: "timestampEpochMicros")
        let state = Logic.state(from: payload, now: captured.addingTimeInterval(50))
        XCTAssertEqual(state.elapsed, 30, accuracy: 0.001)
    }

    func testInfiniteAndNaNDurationBecomeUnknown() {
        XCTAssertEqual(Logic.sanitizedDuration(.infinity), 0)
        XCTAssertEqual(Logic.sanitizedDuration(.nan), 0)
        XCTAssertEqual(Logic.sanitizedDuration(-3), 0)
        XCTAssertEqual(Logic.sanitizedDuration(nil), 0)
        XCTAssertEqual(Logic.sanitizedDuration(12), 12)
        let state = Logic.state(from: playingPayload(["durationMicros": Double.infinity]), now: captured)
        XCTAssertEqual(state.duration, 0)
    }

    func testParentBundleWinsOverHelperProcess() {
        let state = Logic.state(
            from: playingPayload([
                "bundleIdentifier": "com.apple.WebKit.GPU",
                "parentApplicationBundleIdentifier": "com.apple.Safari"
            ]),
            now: captured
        )
        XCTAssertEqual(state.bundleID, "com.apple.Safari")
    }

    func testPlaybackRateStandsInForTheFlag() {
        var payload = playingPayload()
        payload.removeValue(forKey: "playing")
        payload["playbackRate"] = 1
        XCTAssertTrue(Logic.state(from: payload, now: captured).isPlaying)
        payload["playbackRate"] = 0
        XCTAssertFalse(Logic.state(from: payload, now: captured).isPlaying)
    }

    func testEmptyPayloadIsIdle() {
        XCTAssertEqual(Logic.state(from: [:], now: captured), .idle)
    }

    // MARK: artwork

    func testArtworkDecodesFromBase64() {
        let bytes = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01])
        XCTAssertEqual(Logic.decodeArtwork(base64: bytes.base64EncodedString()), bytes)
        let state = Logic.state(from: playingPayload(["artworkData": bytes.base64EncodedString()]), now: captured)
        XCTAssertEqual(state.artworkData, bytes)
    }

    func testArtworkRejectsMissingEmptyAndInvalid() {
        XCTAssertNil(Logic.decodeArtwork(base64: nil))
        XCTAssertNil(Logic.decodeArtwork(base64: ""))
        XCTAssertNil(Logic.decodeArtwork(base64: "@@not base64@@"))
    }

    // MARK: commands

    func testCommandIntegersMatchTheVendoredMRCommandEnum() {
        XCTAssertEqual(NowPlayingCommand.play.mediaRemoteID, 0)
        XCTAssertEqual(NowPlayingCommand.pause.mediaRemoteID, 1)
        XCTAssertEqual(NowPlayingCommand.togglePlayPause.mediaRemoteID, 2)
        XCTAssertEqual(NowPlayingCommand.next.mediaRemoteID, 4)
        XCTAssertEqual(NowPlayingCommand.previous.mediaRemoteID, 5)
    }

    func testSeekMicrosecondsClamp() {
        XCTAssertEqual(Logic.microseconds(fromSeconds: 12.5), 12_500_000)
        XCTAssertEqual(Logic.microseconds(fromSeconds: -4), 0)
        XCTAssertEqual(Logic.microseconds(fromSeconds: .nan), 0)
        XCTAssertEqual(Logic.microseconds(fromSeconds: .infinity), 0)
    }
}
