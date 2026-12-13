import Foundation

/// One decoded line of `mediaremote-adapter stream` output.
struct AdapterUpdate {
    /// `true` when `payload` holds only the keys that changed since the last line.
    let isDiff: Bool
    let payload: [String: Any]
}

/// Splits a byte stream into complete newline-terminated lines, keeping a partial
/// trailing line until the rest arrives. Pipes hand over arbitrary chunks, and a
/// base64 artwork line is routinely hundreds of kilobytes, so one line spans reads.
struct AdapterLineBuffer {
    /// Guard against a stream that never sends a newline.
    static let maxPendingBytes = 32 * 1024 * 1024

    private var pending = Data()

    mutating func append(_ chunk: Data) -> [String] {
        var lines: [String] = []
        var start = chunk.startIndex
        while let newline = chunk[start...].firstIndex(of: 0x0A) {
            pending.append(chunk[start..<newline])
            // A line that is not valid UTF-8 is garbage by definition: skip it.
            if let text = String(bytes: pending, encoding: .utf8) { lines.append(text) }
            pending.removeAll(keepingCapacity: true)
            start = chunk.index(after: newline)
        }
        pending.append(chunk[start...])
        if pending.count > Self.maxPendingBytes { pending.removeAll() }
        return lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

/// Pure parsing, diff-merging and mapping for the adapter's JSON stream. No I/O and
/// no `Date()`: `now` is a parameter so elapsed extrapolation is deterministic.
enum AdapterStreamLogic {

    /// `nil` for anything that isn't a `{"type":"data","payload":{...}}` object:
    /// stray stderr text, a truncated line, other message types.
    static func parse(line: String) -> AdapterUpdate? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            !trimmed.isEmpty,
            let data = trimmed.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data),
            let dict = object as? [String: Any],
            dict["type"] as? String == "data",
            let payload = dict["payload"] as? [String: Any]
        else { return nil }
        return AdapterUpdate(isDiff: dict["diff"] as? Bool ?? false, payload: payload)
    }

    /// Fold an update into the last full payload. A diff overwrites the keys it
    /// carries and removes the ones that became `null`; a full payload replaces
    /// everything (its nulls are dropped as well).
    static func merge(previous: [String: Any], update: AdapterUpdate) -> [String: Any] {
        var merged = update.isDiff ? previous : [:]
        for (key, value) in update.payload {
            if value is NSNull {
                merged.removeValue(forKey: key)
            } else {
                merged[key] = value
            }
        }
        return merged
    }

    /// Map a merged payload to the app's state. Reads the `--micros` key set
    /// (`durationMicros`, `elapsedTimeMicros`, `timestampEpochMicros`) and falls back
    /// to the seconds keys. `elapsed` in the result is the position at `now`:
    /// extrapolated from `elapsedTime` + `timestamp` while playing, clamped to the
    /// duration.
    static func state(from payload: [String: Any], now: Date) -> NowPlayingState {
        let duration = sanitizedDuration(
            seconds(payload, micros: "durationMicros", plain: "duration")
        )
        let captured = seconds(payload, micros: "elapsedTimeMicros", plain: "elapsedTime")
        let isPlaying = playing(payload)

        var state = NowPlayingState(
            title: payload["title"] as? String,
            artist: payload["artist"] as? String,
            album: payload["album"] as? String,
            elapsed: finiteOrZero(captured),
            duration: duration,
            isPlaying: isPlaying,
            bundleID: bundleID(payload),
            artworkData: artwork(payload)
        )
        if let stamp = timestamp(payload) {
            state.elapsed = NowPlayingLogic.interpolatedElapsed(
                state,
                sinceCapture: now.timeIntervalSince(stamp)
            )
        }
        return state
    }

    /// Decode the adapter's base64 artwork. `nil` for missing, empty or invalid input.
    static func decodeArtwork(base64: String?) -> Data? {
        guard let base64, !base64.isEmpty else { return nil }
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters), !data.isEmpty else {
            return nil
        }
        return data
    }

    /// The adapter can report an infinite or NaN duration for live streams
    /// (upstream issue #28). `0` is this app's "unknown".
    static func sanitizedDuration(_ value: Double?) -> TimeInterval {
        guard let value, value.isFinite, value > 0 else { return 0 }
        return value
    }

    /// Seconds -> the microsecond integer `seek` takes. Negative and non-finite
    /// input becomes 0 because the adapter rejects negative positions.
    static func microseconds(fromSeconds seconds: TimeInterval) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        let capped = min(seconds, Double(Int.max / 2_000_000))
        return Int(capped * 1_000_000)
    }

    // MARK: - Field readers

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    private static func seconds(_ payload: [String: Any], micros: String, plain: String) -> Double? {
        if let value = number(payload[micros]) { return value / 1_000_000 }
        return number(payload[plain])
    }

    private static func finiteOrZero(_ value: Double?) -> Double {
        guard let value, value.isFinite else { return 0 }
        return max(0, value)
    }

    private static func playing(_ payload: [String: Any]) -> Bool {
        if let flag = payload["playing"] as? Bool { return flag }
        if let rate = number(payload["playbackRate"]) { return rate > 0 }
        return false
    }

    /// The hosting app wins over the process that owns the session: a browser tab
    /// reports a WebKit helper as `bundleIdentifier` and the browser as the parent.
    private static func bundleID(_ payload: [String: Any]) -> String? {
        if let parent = payload["parentApplicationBundleIdentifier"] as? String, !parent.isEmpty {
            return parent
        }
        return payload["bundleIdentifier"] as? String
    }

    private static func artwork(_ payload: [String: Any]) -> Data? {
        decodeArtwork(base64: payload["artworkData"] as? String)
    }

    private static func timestamp(_ payload: [String: Any]) -> Date? {
        if let micros = number(payload["timestampEpochMicros"]), micros.isFinite {
            return Date(timeIntervalSince1970: micros / 1_000_000)
        }
        if let text = payload["timestamp"] as? String {
            return ISO8601DateFormatter().date(from: text)
        }
        return nil
    }
}
