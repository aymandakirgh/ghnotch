#if DEBUG
import Foundation

/// DEBUG-only pieces of the AI command bar's demo and end-to-end runs.
///
/// `--demo-ai` (and `--demo-hold ai_*`) drive a bar whose dispatcher is `FakeStreamingDispatcher`:
/// no network, no Keychain, its own throwaway defaults suite. `--ai-query "<text>"` submits one
/// query through the REAL dispatcher and the endpoint saved in this (dev) bundle's defaults; the
/// API key store is in-memory, so the user's Keychain items are never read.
enum DemoAI {

    /// The prompt typed by the demo.
    static let prompt = "How does the notch answer?"

    /// A 600-character markdown answer: bold, a list, and two code spans.
    static let answer = "**The notch answers back.**\nEach reply streams in under the field as the model writes it, "
        + "one fresh chunk at a time. Nothing is sent anywhere until you point the bar at a server of your own, "
        + "and a local model works just as well.\n\nA few things worth knowing:\n"
        + "- Local commands like `12 * 8` resolve on-device, instantly.\n"
        + "- Anything else goes to your own endpoint, for example `http://localhost:11434/v1`.\n"
        + "- Collapse the panel mid-answer and the island keeps a small orb breathing until the text is ready.\n\n"
        + "When it finishes, a short peek shows the first line for a few seconds, then the island settles back."

    /// Seconds the fake model thinks before its first token.
    static let thinkSeconds: TimeInterval = 1.2
    /// Gap between chunks of the full run, and of the held steps that need a long stream.
    static let chunkInterval: TimeInterval = 0.08
    static let slowChunkInterval: TimeInterval = 0.25
    static let chunkSize = 10

    // MARK: Launch arguments

    @MainActor static var isDemoRun: Bool {
        CommandLine.arguments.contains("--demo-ai") || DemoReel.isRequested
            || (DemoDriver.holdStep?.hasPrefix("ai_") ?? false)
    }

    /// The text after `--ai-query`, if any.
    static var queryText: String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--ai-query"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    // MARK: Factories

    /// The scripted bar. `hold` shapes the fake model for the step that stays on screen:
    /// thinking never ends, the orb outlasts its capture window.
    @MainActor
    static func makeDemoBar(hold: String?) -> CommandBarViewModel {
        let suite = "company.gh.notch.demo-ai"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let settings = SettingsStore(defaults: defaults, secrets: InMemorySecretStore())
        settings.endpoint = AIEndpoint(baseURL: "http://demo.invalid/v1", model: "demo")
        settings.persistHistory = false
        let fast = DemoReel.isRequested ? DemoReel.chunkInterval : chunkInterval
        let dispatcher = FakeStreamingDispatcher(
            text: answer,
            thinkSeconds: hold == "ai_thinking" ? .infinity : thinkSeconds,
            chunkInterval: hold == "ai_orb" ? slowChunkInterval : fast
        )
        return CommandBarViewModel(settings: settings, dispatcher: dispatcher)
    }

    /// A bar over the real dispatcher and the dev bundle's saved endpoint, without the Keychain.
    @MainActor
    static func makeQueryBar() -> CommandBarViewModel {
        let settings = SettingsStore(defaults: .standard, secrets: InMemorySecretStore())
        return CommandBarViewModel(settings: settings)
    }

    /// Open the panel and submit `text` through the real dispatcher.
    @MainActor
    static func runQuery(_ text: String, bar: CommandBarViewModel, viewModel: NotchViewModel) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            viewModel.handle(.tap)
            try? await Task.sleep(nanoseconds: 400_000_000)
            bar.input = text
            MotionLog.event("ai_submit")
            await bar.submit()
        }
    }
}

/// Streams a fixed text in fixed-size chunks with no network, after a thinking delay.
struct FakeStreamingDispatcher: AIDispatching {
    let text: String
    let thinkSeconds: TimeInterval
    let chunkInterval: TimeInterval

    func complete(prompt: String) async throws -> String { text }

    func stream(prompt: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                if thinkSeconds.isFinite {
                    try? await Task.sleep(nanoseconds: UInt64(thinkSeconds * 1_000_000_000))
                } else {
                    // Thinking for good: wait until the consumer cancels.
                    while !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
                }
                var rest = Substring(text)
                while !rest.isEmpty, !Task.isCancelled {
                    let piece = rest.prefix(DemoAI.chunkSize)
                    rest = rest.dropFirst(DemoAI.chunkSize)
                    continuation.yield(String(piece))
                    try? await Task.sleep(nanoseconds: UInt64(chunkInterval * 1_000_000_000))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
#endif
