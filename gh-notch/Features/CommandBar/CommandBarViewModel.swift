import Foundation
import Observation

/// State for the command-bar input + last result.
///
/// Flow: parse locally first (privacy-first). If a local handler resolves the
/// entry, show it immediately. Otherwise, if an AI endpoint is configured,
/// dispatch the query remotely; if not, show the "configure an endpoint" hint.
@Observable
@MainActor
final class CommandBarViewModel {

    /// Lifecycle of a remote (streamed) answer.
    enum StreamPhase: Equatable {
        case idle
        /// Request sent, no delta yet.
        case thinking
        case streaming
        case done
        case error(String)
    }

    var input: String = ""
    private(set) var result: CommandResult?
    /// True only while waiting for the first delta (the "thinking" state).
    private(set) var isLoading = false
    private(set) var phase: StreamPhase = .idle

    /// Chunks received for the current answer; the island orb pulses on every change.
    private(set) var chunkCount = 0
    /// Where each received chunk landed in the rendered text (drives the fade-in layers).
    private(set) var runs = ChunkRuns()

    var isThinking: Bool { phase == .thinking }
    var isStreaming: Bool { phase == .streaming }
    /// An answer is on its way (thinking or streaming).
    var isBusy: Bool { isThinking || isStreaming }
    /// The answer finished with text to show.
    var hasAnswer: Bool { phase == .done && !(result?.output.isEmpty ?? true) }
    /// First line of the answer as plain text, for the island peek.
    var answerFirstLine: String { AIAnswerText.firstLine(of: result?.output ?? "") }

    /// The answer with its inline markdown interpreted. Cached per received chunk; any
    /// other result (an error, the "configure an endpoint" hint) is rendered on demand.
    var renderedAnswer: AttributedString {
        let output = result?.output ?? ""
        return renderedSource == output ? rendered : AIAnswerText.render(output)
    }
    /// Text received so far for the current remote answer.
    var partialText: String { phase == .idle ? "" : (result?.handledLocally == false ? result?.output ?? "" : "") }

    @ObservationIgnored private let parser: CommandParser
    @ObservationIgnored private let settings: SettingsStore
    /// Test seam: when set, used instead of building a dispatcher from settings.
    @ObservationIgnored private let dispatcherOverride: AIDispatching?
    @ObservationIgnored private let history: CommandHistoryStore
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var rendered = AttributedString()
    @ObservationIgnored private var renderedSource = ""

    /// Bumped on every new dispatch and on `reset()`. A dispatch that finishes
    /// after its generation is superseded discards its result, so a stale remote
    /// answer can't repopulate a bar the user already cleared or collapsed.
    @ObservationIgnored private var generation = 0

    init(
        parser: CommandParser = CommandParser(),
        settings: SettingsStore = .shared,
        dispatcher: AIDispatching? = nil,
        history: CommandHistoryStore? = nil
    ) {
        self.parser = parser
        self.settings = settings
        self.dispatcherOverride = dispatcher
        self.history = history ?? settings.makeHistoryStore()
    }

    /// Parse and resolve the current input. Local commands resolve synchronously;
    /// unrecognized ones dispatch to the configured AI endpoint when available.
    func submit() async {
        guard let local = parser.parse(input) else { return }
        history.persist = settings.persistHistory
        history.add(input)
        if local.handledLocally {
            result = local
            return
        }
        guard settings.canDispatchRemotely else {
            // Keep the parser's "configure an endpoint" hint.
            result = local
            return
        }
        await dispatchRemote(prompt: input)
    }

    /// Live, on-device preview while the user types. Resolves local commands
    /// (math, percentages, counts, transforms…) instantly and shows the result;
    /// never dispatches to the network — that still requires an explicit submit.
    /// Non-local input clears any stale result until the user submits.
    func previewLocal() {
        guard !isLoading else { return }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            result = nil
            return
        }
        if let local = parser.parse(input), local.handledLocally {
            result = local
        } else {
            result = nil
        }
    }

    /// Clear input and result (e.g. on collapse or Esc). Also invalidates any
    /// in-flight remote dispatch so its late answer is discarded.
    func reset() {
        cancelStream()
        history.resetNavigation()
        input = ""
        result = nil
        isLoading = false
        phase = .idle
        clearAnswerCache()
    }

    /// The panel closed. Clears the bar, except while an answer is still on its way: the
    /// island shows it, and it is waiting in the bar when the panel opens again.
    func collapse() {
        guard !isBusy else { return }
        reset()
    }

    /// Run a key through the bar's rules. History and Esc-to-stop act here; `.collapse`
    /// is left to the caller, which owns the panel.
    @discardableResult
    func handle(_ key: CommandBarKey) -> CommandBarKeyAction {
        let action = CommandBarKeyLogic.action(for: key, isBusy: isBusy)
        switch action {
        case .historyPrevious: historyPrevious()
        case .historyNext: historyNext()
        case .cancelStream: cancelStream()
        case .collapse: break
        }
        return action
    }

    private func clearAnswerCache() {
        chunkCount = 0
        runs = ChunkRuns()
        rendered = AttributedString()
        renderedSource = ""
    }

    /// Cancel an in-flight remote answer (Esc); keeps what already arrived.
    func cancelStream() {
        generation &+= 1
        streamTask?.cancel()
        streamTask = nil
        isLoading = false
        if phase == .thinking || phase == .streaming { phase = .idle }
    }

    /// Up arrow in the input: older typed command.
    func historyPrevious() {
        if let text = history.previous(currentInput: input) { input = text }
    }

    /// Down arrow: newer command, then the draft that was being typed.
    func historyNext() {
        if let text = history.next() { input = text }
    }

    /// Whether the panel should stay open (showing content) rather than collapse when the
    /// pointer leaves. Not while an answer is on its way: leaving then collapses the panel
    /// onto the island, which shows the activity and peeks the answer when it is done.
    var shouldStayOpen: Bool {
        !isBusy && (!input.isEmpty || result != nil)
    }

    // MARK: - Remote

    private func dispatchRemote(prompt: String) async {
        streamTask?.cancel()
        generation &+= 1
        let dispatch = generation
        isLoading = true
        phase = .thinking
        result = nil
        clearAnswerCache()

        let dispatcher = dispatcherOverride
            ?? OpenAICompatibleDispatcher(endpoint: settings.endpoint, apiKey: settings.apiKey)
        let task = Task { [weak self] in
            var text = ""
            do {
                for try await delta in dispatcher.stream(prompt: prompt) {
                    // A superseded or cancelled dispatch must not touch newer state.
                    guard let self, dispatch == self.generation, !Task.isCancelled else { return }
                    text += delta
                    self.receive(text: text, delta: delta)
                }
                guard let self, dispatch == self.generation, !Task.isCancelled else { return }
                self.isLoading = false
                self.phase = .done
                #if DEBUG
                MotionLog.event("ai_done")
                #endif
            } catch {
                guard let self, dispatch == self.generation, !Task.isCancelled else { return }
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.isLoading = false
                self.phase = .error(message)
                self.result = CommandResult(output: message, handledLocally: false)
            }
        }
        streamTask = task
        await task.value
    }

    /// One more chunk of the answer arrived.
    private func receive(text: String, delta: String) {
        #if DEBUG
        if MotionLog.isEnabled {
            if chunkCount == 0 { MotionLog.event("ai_first_token") }
            MotionLog.sample("ai_delta", [Double(delta.count), Double(text.count)])
        }
        #endif
        rendered = AIAnswerText.render(text)
        renderedSource = text
        runs.record(renderedLength: rendered.characters.count, at: ProcessInfo.processInfo.systemUptime)
        chunkCount += 1
        isLoading = false
        phase = .streaming
        result = CommandResult(output: text, handledLocally: false)
    }
}
