import Foundation

/// A transport command the notch can issue to whatever is playing.
enum NowPlayingCommand: Equatable {
    case play
    case pause
    case togglePlayPause
    case next
    case previous

    /// The MRCommand integer `mediaremote-adapter send` expects. Checked against
    /// `typedef enum { kMRPlay = 0, kMRPause = 1, kMRTogglePlayPause = 2, kMRStop = 3,
    /// kMRNextTrack = 4, kMRPreviousTrack = 5 ... } MRCommand` in the vendored
    /// ThirdParty/mediaremote-adapter/src/private/MediaRemote.h (v0.9.1).
    var mediaRemoteID: Int {
        switch self {
        case .play: return 0
        case .pause: return 1
        case .togglePlayPause: return 2
        case .next: return 4
        case .previous: return 5
        }
    }
}

/// A `NowPlayingSource` that can also be told what to do. Kept apart from the base
/// protocol so the read-only fakes and the selection policy stay untouched.
protocol NowPlayingControllableSource: NowPlayingSource {
    func send(_ command: NowPlayingCommand) async
    /// Absolute position in seconds.
    func seek(to seconds: TimeInterval) async
}
