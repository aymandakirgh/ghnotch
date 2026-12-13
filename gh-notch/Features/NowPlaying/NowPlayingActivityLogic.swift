import Foundation

/// What the island should do about music, as a pure function of two successive
/// now-playing snapshots. `NowPlayingActivityCoordinator` feeds the effects to the
/// notch state machine; nothing here touches a view model or a clock.
enum NowPlayingPhase: Equatable {
    /// No track, nothing to show.
    case none
    case playing
    /// A track is loaded but not playing: the island stays, the bars lie flat.
    case paused
}

/// The slice of `NowPlayingState` the island cares about. Position changes and
/// artwork refreshes never produce a new snapshot, so they never move the island.
struct NowPlayingSnapshot: Equatable {
    var phase: NowPlayingPhase
    var trackIdentity: String?

    static let idle = NowPlayingSnapshot(phase: .none, trackIdentity: nil)

    init(phase: NowPlayingPhase, trackIdentity: String?) {
        self.phase = phase
        self.trackIdentity = trackIdentity
    }

    init(_ state: NowPlayingState) {
        self.phase = NowPlayingActivityLogic.phase(of: state)
        self.trackIdentity = state.trackIdentity
    }
}

enum NowPlayingEffect: Equatable {
    /// Music started: make the now-playing activity the island's resting state.
    case activate
    /// A different track began while music was already on screen.
    case peek(trackIdentity: String)
    /// Music stopped: drop the resting activity.
    case deactivate
}

enum NowPlayingActivityLogic {

    /// How long a track-change peek stays up before the island settles back.
    static let peekDuration: TimeInterval = 3.0

    static func phase(of state: NowPlayingState) -> NowPlayingPhase {
        guard state.hasTrack else { return .none }
        return state.isPlaying ? .playing : .paused
    }

    /// Effects of moving from `old` to `new`. The first track after silence widens the
    /// island without a peek (the widening is the announcement); a peek only follows a
    /// change of track while music was already showing.
    static func effects(from old: NowPlayingSnapshot, to new: NowPlayingSnapshot) -> [NowPlayingEffect] {
        guard new.phase != .none else {
            return old.phase == .none ? [] : [.deactivate]
        }
        guard old.phase != .none else { return [.activate] }
        if let identity = new.trackIdentity, identity != old.trackIdentity {
            return [.peek(trackIdentity: identity)]
        }
        return []
    }
}

// MARK: - Notch payloads

extension ActivityID {
    /// The resting activity music owns while a track is loaded.
    static let nowPlaying = ActivityID(raw: "nowplaying")
}

extension PeekContent {
    private static let nowPlayingPrefix = "nowplaying:"

    /// A track-change peek. The id carries the track so a second change restarts the timer.
    static func nowPlaying(trackIdentity: String) -> PeekContent {
        PeekContent(
            id: nowPlayingPrefix + trackIdentity,
            duration: NowPlayingActivityLogic.peekDuration
        )
    }

    var isNowPlaying: Bool { id.hasPrefix(Self.nowPlayingPrefix) }
}
