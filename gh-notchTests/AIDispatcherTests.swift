import XCTest
@testable import gh_notch

final class AIDispatcherTests: XCTestCase {

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    private let endpoint = AIEndpoint(baseURL: "https://example.com/v1", model: "test-model")

    override func tearDown() {
        MockURLProtocol.handler = nil
        super.tearDown()
    }

    /// Build an HTTP response for a given status, throwing if construction fails.
    private static func response(_ request: URLRequest, status: Int) throws -> HTTPURLResponse {
        let url = request.url ?? URL(fileURLWithPath: "/")
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            throw URLError(.badServerResponse)
        }
        return response
    }

    func testSuccessfulCompletionReturnsContent() async throws {
        MockURLProtocol.handler = { request in
            let json = #"{"choices":[{"message":{"role":"assistant","content":"Paris"}}]}"#
            return (try Self.response(request, status: 200), Data(json.utf8))
        }
        let dispatcher = OpenAICompatibleDispatcher(endpoint: endpoint, apiKey: "sk-test", session: makeSession())
        let reply = try await dispatcher.complete(prompt: "capital of France?")
        XCTAssertEqual(reply, "Paris")
    }

    func testHTTPErrorThrows() async {
        MockURLProtocol.handler = { request in
            (try Self.response(request, status: 500), Data())
        }
        let dispatcher = OpenAICompatibleDispatcher(endpoint: endpoint, apiKey: "", session: makeSession())
        do {
            _ = try await dispatcher.complete(prompt: "hi")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIDispatchError, .http(500))
        }
    }

    func testUnconfiguredEndpointThrows() async {
        let dispatcher = OpenAICompatibleDispatcher(endpoint: .empty, apiKey: "", session: makeSession())
        do {
            _ = try await dispatcher.complete(prompt: "hi")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIDispatchError, .notConfigured)
        }
    }

    func testEmptyChoicesThrows() async {
        MockURLProtocol.handler = { request in
            (try Self.response(request, status: 200), Data(#"{"choices":[]}"#.utf8))
        }
        let dispatcher = OpenAICompatibleDispatcher(endpoint: endpoint, apiKey: "", session: makeSession())
        do {
            _ = try await dispatcher.complete(prompt: "hi")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIDispatchError, .emptyResponse)
        }
    }

    // MARK: - Streaming

    private func sse(
        _ request: URLRequest,
        status: Int = 200,
        type: String = "text/event-stream"
    ) throws -> HTTPURLResponse {
        let url = request.url ?? URL(fileURLWithPath: "/")
        guard let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": type]
        ) else { throw URLError(.badServerResponse) }
        return response
    }

    private func collect(_ stream: AsyncThrowingStream<String, Error>) async throws -> [String] {
        var out: [String] = []
        for try await piece in stream { out.append(piece) }
        return out
    }

    func testStreamYieldsDeltasInOrder() async throws {
        MockURLProtocol.handler = { request in
            let body = """
            data: {"choices":[{"delta":{"role":"assistant","content":""}}]}

            data: {"choices":[{"delta":{"content":"Par"}}]}

            data: {"choices":[{"delta":{"content":"is"}}]}

            data: [DONE]


            """
            return (try self.sse(request), Data(body.utf8))
        }
        let dispatcher = OpenAICompatibleDispatcher(endpoint: endpoint, apiKey: "k", session: makeSession())
        let pieces = try await collect(dispatcher.stream(prompt: "capital?"))
        XCTAssertEqual(pieces, ["Par", "is"])
    }

    func testStreamRequestBodyAsksForStreaming() async throws {
        var sentStream: Bool?
        MockURLProtocol.handler = { request in
            let data = request.httpBody ?? request.httpBodyStream.flatMap { stream -> Data? in
                stream.open()
                defer { stream.close() }
                var collected = Data()
                var buffer = [UInt8](repeating: 0, count: 1024)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    collected.append(buffer, count: count)
                }
                return collected
            }
            if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                sentStream = json["stream"] as? Bool
            }
            let body = "data: {\"choices\":[{\"delta\":{\"content\":\"x\"}}]}\n\ndata: [DONE]\n\n"
            return (try self.sse(request), Data(body.utf8))
        }
        let dispatcher = OpenAICompatibleDispatcher(endpoint: endpoint, apiKey: "", session: makeSession())
        _ = try await collect(dispatcher.stream(prompt: "hi"))
        XCTAssertEqual(sentStream, true)
    }

    func testStreamFallsBackToJSONBody() async throws {
        MockURLProtocol.handler = { request in
            let json = #"{"choices":[{"message":{"role":"assistant","content":"Paris"}}]}"#
            return (try self.sse(request, type: "application/json"), Data(json.utf8))
        }
        let dispatcher = OpenAICompatibleDispatcher(endpoint: endpoint, apiKey: "", session: makeSession())
        let pieces = try await collect(dispatcher.stream(prompt: "hi"))
        XCTAssertEqual(pieces, ["Paris"])
    }

    func testStreamHTTPErrorThrows() async {
        MockURLProtocol.handler = { request in (try self.sse(request, status: 401), Data()) }
        let dispatcher = OpenAICompatibleDispatcher(endpoint: endpoint, apiKey: "", session: makeSession())
        do {
            _ = try await collect(dispatcher.stream(prompt: "hi"))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIDispatchError, .http(401))
        }
    }

    func testStreamErrorEventThrows() async {
        MockURLProtocol.handler = { request in
            (try self.sse(request), Data("data: {\"error\":{\"message\":\"boom\"}}\n\n".utf8))
        }
        let dispatcher = OpenAICompatibleDispatcher(endpoint: endpoint, apiKey: "", session: makeSession())
        do {
            _ = try await collect(dispatcher.stream(prompt: "hi"))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIDispatchError, .stream("boom"))
        }
    }

    func testStreamWithoutDeltasIsEmptyResponse() async {
        MockURLProtocol.handler = { request in (try self.sse(request), Data("data: [DONE]\n\n".utf8)) }
        let dispatcher = OpenAICompatibleDispatcher(endpoint: endpoint, apiKey: "", session: makeSession())
        do {
            _ = try await collect(dispatcher.stream(prompt: "hi"))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIDispatchError, .emptyResponse)
        }
    }

    func testStreamUnconfiguredThrows() async {
        let dispatcher = OpenAICompatibleDispatcher(endpoint: .empty, apiKey: "", session: makeSession())
        do {
            _ = try await collect(dispatcher.stream(prompt: "hi"))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? AIDispatchError, .notConfigured)
        }
    }
}

/// Intercepts URLSession requests so the dispatcher can be tested without network.
final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = MockURLProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
