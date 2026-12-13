import Foundation

/// What one SSE event of an OpenAI-compatible chat-completions stream means.
enum ChatStreamItem: Equatable {
    case delta(String)
    case done
    case error(String)
}

/// Maps SSE events from `/chat/completions` with `stream: true` (OpenAI, and
/// Ollama's compatible endpoint) to `ChatStreamItem`.
enum ChatStreamDecoder {

    /// Returns `nil` for events that carry nothing to show (role-only first
    /// chunk, empty deltas, usage-only chunks).
    static func decode(_ event: SSEEvent) -> ChatStreamItem? {
        let payload = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
        if payload == "[DONE]" { return .done }
        guard let data = payload.data(using: .utf8),
              let chunk = try? JSONDecoder().decode(Chunk.self, from: data) else {
            return .error("Could not read the model's response.")
        }
        if let error = chunk.error { return .error(error.text) }
        guard let choice = chunk.choices?.first else { return nil }
        if let content = choice.delta?.content, !content.isEmpty { return .delta(content) }
        if let reason = choice.finish_reason, !reason.isEmpty { return .done }
        return nil
    }

    // Property names mirror the wire format.
    // swiftlint:disable identifier_name
    private struct Chunk: Decodable {
        let choices: [Choice]?
        let error: StreamError?
    }

    private struct Choice: Decodable {
        let delta: Delta?
        let finish_reason: String?
    }

    private struct Delta: Decodable {
        let content: String?
    }
    // swiftlint:enable identifier_name

    /// `{"error":{"message":"…"}}` or `{"error":"…"}`.
    private struct StreamError: Decodable {
        let text: String

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let plain = try? container.decode(String.self) {
                text = plain
            } else {
                let object = try container.decode(Wrapped.self)
                text = object.message ?? "The server reported an error."
            }
        }

        private struct Wrapped: Decodable { let message: String? }
    }
}
