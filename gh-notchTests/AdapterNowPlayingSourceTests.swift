@testable import gh_notch
import XCTest

/// Scripted transport: nothing here launches perl.
private final class FakeAdapterTransport: AdapterTransport {
    var runResult: Int32?
    var events: [AdapterStreamEvent] = []
    private(set) var runs: [[String]] = []
    private(set) var streams: [[String]] = []

    init(runResult: Int32? = 0) {
        self.runResult = runResult
    }

    func run(_ arguments: [String], timeout: TimeInterval) async -> Int32? {
        runs.append(arguments)
        return runResult
    }

    func stream(_ arguments: [String]) -> AsyncStream<AdapterStreamEvent> {
        streams.append(arguments)
        let scripted = events
        return AsyncStream { continuation in
            for event in scripted { continuation.yield(event) }
            continuation.finish()
        }
    }
}

final class AdapterNowPlayingSourceTests: XCTestCase {

    private let epoch = Date(timeIntervalSince1970: 1_000)

    private func chunk(_ text: String) -> AdapterStreamEvent { .data(Data(text.utf8)) }

    private func collect(_ source: AdapterNowPlayingSource) async -> [NowPlayingState] {
        var states: [NowPlayingState] = []
        for await state in source.updates { states.append(state) }
        return states
    }

    // MARK: probe

    func testProbeUsesGetExitStatusAndNeverTest() async {
        let transport = FakeAdapterTransport(runResult: 0)
        let source = AdapterNowPlayingSource(transport: transport)
        let ok = await source.probe()
        XCTAssertTrue(ok)
        XCTAssertEqual(transport.runs, [["get"]])
    }

    func testProbeFailsOnNonZeroExitAndOnTimeout() async {
        let failing = AdapterNowPlayingSource(transport: FakeAdapterTransport(runResult: 1))
        let failed = await failing.probe()
        XCTAssertFalse(failed)
        let hung = AdapterNowPlayingSource(transport: FakeAdapterTransport(runResult: nil))
        let timedOut = await hung.probe()
        XCTAssertFalse(timedOut)
    }

    // MARK: stream

    func testStreamMergesDiffsAcrossLinesAndChunks() async {
        let transport = FakeAdapterTransport()
        let full = "{\"type\":\"data\",\"diff\":false,"
            + "\"payload\":{\"title\":\"A\",\"artist\":\"B\",\"playing\":true}}\n"
        let diff = "{\"type\":\"data\",\"diff\":true,\"payload\":{\"title\":\"C\",\"artist\":null}}\n"
        transport.events = [
            chunk("not json at all\n"),
            chunk(String(full.prefix(30))),
            chunk(String(full.dropFirst(30))),
            chunk(diff),
            .exited(0)
        ]
        let source = AdapterNowPlayingSource(transport: transport, now: { self.epoch })
        let states = await collect(source)
        XCTAssertEqual(states.map(\.title), ["A", "C"])
        XCTAssertEqual(states.last?.artist, nil)
        XCTAssertEqual(states.first?.artist, "B")
        XCTAssertEqual(transport.streams, [["stream", "--micros"]])
    }

    func testNonZeroExitFinishesTheStreamAndIsRecordedWithoutRelaunch() async {
        let transport = FakeAdapterTransport()
        transport.events = [.exited(1)]
        let source = AdapterNowPlayingSource(transport: transport)
        XCTAssertNil(source.lastExitStatus)
        let states = await collect(source)
        XCTAssertTrue(states.isEmpty)
        XCTAssertEqual(source.lastExitStatus, 1)
        XCTAssertEqual(transport.streams.count, 1)
    }

    // MARK: commands

    func testSendAndSeekBuildTheAdapterArguments() async {
        let transport = FakeAdapterTransport()
        let source = AdapterNowPlayingSource(transport: transport)
        await source.send(.next)
        await source.send(.togglePlayPause)
        await source.seek(to: 90.5)
        await source.seek(to: -3)
        XCTAssertEqual(transport.runs, [["send", "4"], ["send", "2"], ["seek", "90500000"], ["seek", "0"]])
    }
}
