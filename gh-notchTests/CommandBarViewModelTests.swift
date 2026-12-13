import XCTest
@testable import gh_notch

@MainActor
final class CommandBarViewModelTests: XCTestCase {

    private func makeSettings(configured: Bool) -> SettingsStore {
        let defaults = UserDefaults(suiteName: UUID().uuidString) ?? .standard
        let store = SettingsStore(defaults: defaults, secrets: InMemorySecretStore())
        if configured {
            store.endpoint = .openAI
        }
        return store
    }

    func testLocalCommandResolvesWithoutDispatch() async {
        let viewModel = CommandBarViewModel(
            settings: makeSettings(configured: true),
            dispatcher: FailingDispatcher()
        )
        viewModel.input = "2 + 2"
        await viewModel.submit()
        XCTAssertEqual(viewModel.result?.output, "4")
        XCTAssertEqual(viewModel.result?.handledLocally, true)
    }

    func testRemoteDispatchWhenConfigured() async {
        let viewModel = CommandBarViewModel(
            settings: makeSettings(configured: true),
            dispatcher: StubDispatcher(reply: "Paris")
        )
        viewModel.input = "capital of France"
        await viewModel.submit()
        XCTAssertEqual(viewModel.result?.output, "Paris")
        XCTAssertEqual(viewModel.result?.handledLocally, false)
        XCTAssertFalse(viewModel.isLoading)
    }

    func testUnconfiguredShowsLocalHint() async {
        let viewModel = CommandBarViewModel(
            settings: makeSettings(configured: false),
            dispatcher: StubDispatcher(reply: "should not be used")
        )
        viewModel.input = "capital of France"
        await viewModel.submit()
        XCTAssertEqual(viewModel.result?.handledLocally, false)
        XCTAssertTrue(viewModel.result?.output.contains("Settings") ?? false)
    }

    func testShouldStayOpenReflectsInteraction() {
        let viewModel = CommandBarViewModel(settings: makeSettings(configured: false))
        XCTAssertFalse(viewModel.shouldStayOpen)
        viewModel.input = "hi"
        XCTAssertTrue(viewModel.shouldStayOpen)
        viewModel.reset()
        XCTAssertFalse(viewModel.shouldStayOpen)
    }

    func testPreviewShowsLocalResultWithoutDispatch() {
        let viewModel = CommandBarViewModel(
            settings: makeSettings(configured: true),
            dispatcher: FailingDispatcher()
        )
        viewModel.input = "2 + 2"
        viewModel.previewLocal()
        XCTAssertEqual(viewModel.result?.output, "4")
        XCTAssertEqual(viewModel.result?.handledLocally, true)
    }

    func testPreviewNeverGoesRemoteForNonLocalInput() {
        let viewModel = CommandBarViewModel(
            settings: makeSettings(configured: true),
            dispatcher: FailingDispatcher()
        )
        viewModel.input = "capital of France"
        viewModel.previewLocal()
        XCTAssertNil(viewModel.result)
    }

    func testPreviewClearsResultWhenEmptied() {
        let viewModel = CommandBarViewModel(settings: makeSettings(configured: true))
        viewModel.input = "2 + 2"
        viewModel.previewLocal()
        XCTAssertNotNil(viewModel.result)
        viewModel.input = ""
        viewModel.previewLocal()
        XCTAssertNil(viewModel.result)
    }

    // MARK: - Streaming

    private func makeVM(_ dispatcher: AIDispatching) -> CommandBarViewModel {
        let settings = makeSettings(configured: true)
        let defaults = UserDefaults(suiteName: UUID().uuidString) ?? .standard
        return CommandBarViewModel(
            settings: settings,
            dispatcher: dispatcher,
            history: CommandHistoryStore(defaults: defaults, persist: false)
        )
    }

    func testStreamingAccumulatesAndFinishesDone() async {
        let viewModel = makeVM(ScriptedDispatcher(pieces: ["Par", "is"]))
        viewModel.input = "capital of France"
        await viewModel.submit()
        XCTAssertEqual(viewModel.result?.output, "Paris")
        XCTAssertEqual(viewModel.phase, .done)
        XCTAssertFalse(viewModel.isThinking)
        XCTAssertFalse(viewModel.isLoading)
        XCTAssertEqual(viewModel.result?.handledLocally, false)
    }

    func testThinkingUntilFirstDeltaThenStreaming() async {
        let gate = Gate()
        let viewModel = makeVM(ScriptedDispatcher(pieces: ["a", "b"], gate: gate))
        viewModel.input = "question"
        let task = Task { await viewModel.submit() }
        await gate.waitUntilBlocked()
        XCTAssertTrue(viewModel.isThinking)
        XCTAssertTrue(viewModel.isLoading)
        await gate.release()
        await task.value
        XCTAssertEqual(viewModel.phase, .done)
    }

    func testErrorPhase() async {
        let viewModel = makeVM(FailingDispatcher())
        viewModel.input = "question"
        await viewModel.submit()
        XCTAssertEqual(viewModel.phase, .error(AIDispatchError.emptyResponse.errorDescription ?? ""))
        XCTAssertEqual(viewModel.result?.handledLocally, false)
    }

    func testResetCancelsInFlightStream() async {
        let gate = Gate()
        let viewModel = makeVM(ScriptedDispatcher(pieces: ["late"], gate: gate))
        viewModel.input = "question"
        let task = Task { await viewModel.submit() }
        await gate.waitUntilBlocked()
        viewModel.reset()
        await gate.release()
        await task.value
        XCTAssertNil(viewModel.result)
        XCTAssertEqual(viewModel.phase, .idle)
    }

    func testSubmitRecordsTypedCommandNotAnswer() async {
        let defaults = UserDefaults(suiteName: UUID().uuidString) ?? .standard
        let history = CommandHistoryStore(defaults: defaults, persist: true)
        let viewModel = CommandBarViewModel(
            settings: makeSettings(configured: true),
            dispatcher: StubDispatcher(reply: "ANSWER"),
            history: history
        )
        viewModel.input = "capital of France"
        await viewModel.submit()
        XCTAssertEqual(history.history.entries, ["capital of France"])
        viewModel.input = "draft"
        viewModel.historyPrevious()
        XCTAssertEqual(viewModel.input, "capital of France")
        viewModel.historyNext()
        XCTAssertEqual(viewModel.input, "draft")
    }
}

private struct StubDispatcher: AIDispatching {
    let reply: String
    func complete(prompt: String) async throws -> String { reply }
}

private struct FailingDispatcher: AIDispatching {
    func complete(prompt: String) async throws -> String {
        throw AIDispatchError.emptyResponse
    }
}

/// Blocks a scripted stream until the test releases it.
private actor Gate {
    private var blocked = false
    private var waiter: CheckedContinuation<Void, Never>?
    private var released = false

    func block() async {
        blocked = true
        if released { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func waitUntilBlocked() async {
        while !blocked { await Task.yield() }
    }

    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}

private struct ScriptedDispatcher: AIDispatching {
    let pieces: [String]
    var gate: Gate?

    func complete(prompt: String) async throws -> String { pieces.joined() }

    func stream(prompt: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await gate?.block()
                for piece in pieces where !Task.isCancelled { continuation.yield(piece) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
