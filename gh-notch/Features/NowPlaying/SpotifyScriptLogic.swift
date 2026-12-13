import Foundation

/// What one Spotify poll returned, before artwork is attached.
struct SpotifySnapshot: Equatable {
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var position: TimeInterval
    var isPlaying: Bool
    var artworkURL: URL?

    static let bundleID = "com.spotify.client"

    func state(artworkData: Data?) -> NowPlayingState {
        NowPlayingState(
            title: title,
            artist: artist,
            album: album,
            elapsed: position,
            duration: duration,
            isPlaying: isPlaying,
            bundleID: Self.bundleID,
            artworkData: artworkData
        )
    }
}

enum SpotifyPoll: Equatable {
    case notRunning
    case stopped
    case track(SpotifySnapshot)
    /// Output that matched none of the shapes the script produces.
    case malformed
}

/// Script text and output parsing for the Spotify fallback. Pure, so nothing here
/// ever runs AppleScript.
///
/// Music.app has no source on purpose: its scripting interface is reported broken on
/// recent macOS (Apple Developer Forums thread 801357: AppleScript, Shortcuts and
/// ScriptingBridge all fail against Music, no fix recorded), so a source would only
/// produce silent failures. Revisit once someone verifies it on a current release.
enum SpotifyScriptLogic {

    /// Separator between fields in the script output, ASCII 30 (record separator).
    static let separator = "\u{1E}"

    /// `application "Spotify" is running` does not launch Spotify or send it an Apple
    /// event, so the Automation prompt only appears once Spotify is really polled.
    static let pollScript = """
    if application "Spotify" is not running then return "notrunning"
    tell application "Spotify"
        set playerState to player state as text
        if playerState is "stopped" then return "stopped"
        set sep to ASCII character 30
        set t to current track
        return playerState & sep & (name of t) & sep & (artist of t) & sep & (album of t) \
        & sep & ((duration of t) as text) & sep & (player position as text) & sep & (artwork url of t)
    end tell
    """

    static func script(for command: NowPlayingCommand) -> String {
        let verb: String
        switch command {
        case .play: verb = "play"
        case .pause: verb = "pause"
        case .togglePlayPause: verb = "playpause"
        case .next: verb = "next track"
        case .previous: verb = "previous track"
        }
        return "tell application \"Spotify\" to \(verb)"
    }

    static func seekScript(seconds: TimeInterval) -> String {
        let clamped = seconds.isFinite ? max(0, seconds) : 0
        // String(format:) uses the C locale, so the decimal separator is always ".".
        return "tell application \"Spotify\" to set player position to \(String(format: "%.2f", clamped))"
    }

    static func parse(_ output: String) -> SpotifyPoll {
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text == "notrunning" { return .notRunning }
        if text == "stopped" { return .stopped }

        let fields = text.components(separatedBy: separator)
        guard fields.count == 7 else { return .malformed }
        let isPlaying: Bool
        switch fields[0] {
        case "playing": isPlaying = true
        case "paused": isPlaying = false
        default: return .malformed
        }
        guard let durationMillis = number(fields[4]), let position = number(fields[5]) else {
            return .malformed
        }
        return .track(
            SpotifySnapshot(
                title: fields[1],
                artist: fields[2],
                album: fields[3],
                duration: AdapterStreamLogic.sanitizedDuration(durationMillis / 1000),
                position: position.isFinite ? max(0, position) : 0,
                isPlaying: isPlaying,
                artworkURL: artworkURL(fields[6])
            )
        )
    }

    /// Only https artwork is fetched, and only when the string is a real URL.
    static func artworkURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https", url.host != nil else {
            return nil
        }
        return url
    }

    /// Whether a fresh poll is worth publishing. A song change, a pause, a different
    /// length or a seek (position off the extrapolated one by over `tolerance`) all
    /// are; ordinary playback is not, because the store extrapolates between polls.
    static func shouldEmit(
        previous: NowPlayingState?,
        previousAt: Date,
        next: NowPlayingState,
        now: Date,
        tolerance: TimeInterval = 1.5
    ) -> Bool {
        guard let previous else { return true }
        if previous.trackIdentity != next.trackIdentity { return true }
        if previous.isPlaying != next.isPlaying { return true }
        if previous.duration != next.duration { return true }
        let expected = NowPlayingLogic.interpolatedElapsed(previous, sinceCapture: now.timeIntervalSince(previousAt))
        return abs(expected - next.elapsed) > tolerance
    }

    /// AppleScript writes numbers with the user's decimal separator on some setups.
    private static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}
