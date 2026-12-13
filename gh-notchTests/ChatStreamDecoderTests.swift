import XCTest
@testable import gh_notch

final class ChatStreamDecoderTests: XCTestCase {

    private func decode(_ json: String) -> ChatStreamItem? {
        ChatStreamDecoder.decode(SSEEvent(event: nil, data: json, id: nil))
    }

    func testDelta() {
        XCTAssertEqual(decode(#"{"choices":[{"delta":{"content":"Hel"},"finish_reason":null}]}"#), .delta("Hel"))
    }

    func testRoleOnlyChunkIsIgnored() {
        XCTAssertNil(decode(#"{"choices":[{"delta":{"role":"assistant","content":""}}]}"#))
    }

    func testFinishReasonIsDone() {
        XCTAssertEqual(decode(#"{"choices":[{"delta":{},"finish_reason":"stop"}]}"#), .done)
    }

    func testDoneSentinel() {
        XCTAssertEqual(decode("[DONE]"), .done)
    }

    func testErrorObject() {
        XCTAssertEqual(decode(#"{"error":{"message":"rate limited","type":"x"}}"#), .error("rate limited"))
    }

    func testErrorString() {
        XCTAssertEqual(decode(#"{"error":"model not found"}"#), .error("model not found"))
    }

    func testMalformedJSONIsError() {
        guard case .error = decode("{nope") else { return XCTFail("expected error") }
    }

    func testUsageOnlyChunkIgnored() {
        XCTAssertNil(decode(#"{"choices":[],"usage":{"total_tokens":3}}"#))
    }
}
