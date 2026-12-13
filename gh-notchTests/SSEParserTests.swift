import XCTest
@testable import gh_notch

final class SSEParserTests: XCTestCase {

    private func parse(_ chunks: [String]) -> [SSEEvent] {
        var parser = SSEParser()
        var events: [SSEEvent] = []
        for chunk in chunks { events += parser.feed(chunk) }
        events += parser.finish()
        return events
    }

    func testSingleEventLF() {
        XCTAssertEqual(parse(["data: hello\n\n"]), [SSEEvent(event: nil, data: "hello", id: nil)])
    }

    func testCRLFAndLoneCR() {
        XCTAssertEqual(parse(["data: a\r\n\r\ndata: b\r\r"]).map(\.data), ["a", "b"])
    }

    func testCRLFSplitAcrossChunks() {
        XCTAssertEqual(parse(["data: a\r", "\n\r", "\n"]).map(\.data), ["a"])
    }

    func testPartialLineAcrossChunks() {
        XCTAssertEqual(parse(["da", "ta: hel", "lo\n", "\n"]).map(\.data), ["hello"])
    }

    func testByteAtATimeEqualsWhole() {
        let text = "event: x\ndata: one\ndata: two\n\n: ping\ndata: three\n\n"
        let whole = parse([text])
        let split = parse(text.map { String($0) })
        XCTAssertEqual(whole, split)
        XCTAssertEqual(whole.map(\.data), ["one\ntwo", "three"])
        XCTAssertEqual(whole.first?.event, "x")
    }

    func testCommentsIgnored() {
        XCTAssertEqual(parse([": keepalive\n\n"]), [])
    }

    func testMultiLineDataJoinedWithNewline() {
        XCTAssertEqual(parse(["data: a\ndata: b\ndata\n\n"]).map(\.data), ["a\nb\n"])
    }

    func testUTF8SplitAcrossChunks() {
        var parser = SSEParser()
        let bytes = Array("data: caffè\n\n".utf8)
        let cut = bytes.count - 4 // inside the two-byte "è"
        var events = parser.feed(Data(bytes[..<cut]))
        events += parser.feed(Data(bytes[cut...]))
        XCTAssertEqual(events.map(\.data), ["caffè"])
    }

    func testFinalFlushDispatchesUnterminatedEvent() {
        var parser = SSEParser()
        XCTAssertEqual(parser.feed("data: tail"), [])
        XCTAssertEqual(parser.finish().map(\.data), ["tail"])
    }

    func testBlankLineWithoutDataDispatchesNothing() {
        XCTAssertEqual(parse(["\n\n\nevent: x\n\n"]), [])
    }

    func testNoSpaceAfterColon() {
        XCTAssertEqual(parse(["data:x\n\n"]).map(\.data), ["x"])
    }
}
