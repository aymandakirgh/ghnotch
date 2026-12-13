import AppKit
import Foundation
import Observation

/// Observable now-playing state for the notch UI. Owns backend selection through
/// `NowPlayingSourceSelection`, subscribes to the chosen source, and exposes the
/// current track, decoded artwork, faux visualizer bars and transport intents.
///
/// A backend whose stream ends is not relaunched: it is marked failed for this run
/// and selection moves down the chain. `start()` clears that and begins again.
/// `stop()` ends the subscription (which terminates the backend's process) and clears
/// the state, so the island retracts.
@Observable
@MainActor
final class NowPlayingStore {

    private(set) var state: NowPlayingState = .idle
    private(set) var artwork: NSImage?
    /// Accent colour derived from the artwork (lifted for contrast on black), computed
    /// once per artwork, not per frame. `nil` without artwork.
    private(set) var accent: ArtworkRGB?
    private(set) var bars: [Double]
    /// The backend currently feeding `state`, `nil` when none could be used.
    private(set) var activeBackend: NowPlayingBackend?

    var isAvailable: Bool { activeBackend != nil }

    @ObservationIgnored private let sources: [NowPlayingBackend: any NowPlayingControllableSource]
    @ObservationIgnored private let osVersion: (major: Int, minor: Int)
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let barCount: Int
    @ObservationIgnored private var failed: Set<NowPlayingBackend> = []
    @ObservationIgnored private var subscription: Task<Void, Never>?
    @ObservationIgnored private var captureDate: Date
    @ObservationIgnored private var decodedArtworkData: Data?
    @ObservationIgnored private let artworkDecoder: any ArtworkDecoding
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    /// Bumped for every new cover, so a decode that finishes after the track moved on is dropped.
    @ObservationIgnored private var artworkGeneration = 0

    init(
        sources: [NowPlayingBackend: any NowPlayingControllableSource],
        osVersion: (major: Int, minor: Int) = NowPlayingStore.currentOSVersion(),
        barCount: Int = 5,
        now: @escaping () -> Date = MotionClock.now,
        artworkDecoder: any ArtworkDecoding = CachedArtworkDecoder()
    ) {
        self.sources = sources
        self.artworkDecoder = artworkDecoder
        self.osVersion = osVersion
        self.barCount = max(0, barCount)
        self.now = now
        self.captureDate = now()
        self.bars = Array(repeating: 0, count: max(0, barCount))
    }

    nonisolated static func currentOSVersion() -> (major: Int, minor: Int) {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return (version.majorVersion, version.minorVersion)
    }

    // MARK: Lifecycle

    /// Probe the chain, subscribe to the best backend. Safe to call again to recover.
    func start() async {
        subscription?.cancel()
        failed = []
        await selectAndSubscribe()
    }

    func stop() {
        subscription?.cancel()
        subscription = nil
        activeBackend = nil
        apply(.idle)
    }

    private func selectAndSubscribe() async {
        var probes: [NowPlayingBackend: Bool] = [:]
        for backend in NowPlayingSourceSelection.order {
            guard let source = sources[backend], !failed.contains(backend), isEligible(backend) else {
                probes[backend] = false
                continue
            }
            let ok = await source.probe()
            probes[backend] = ok
            if ok { break }
        }
        guard !Task.isCancelled else { return }
        guard
            let chosen = NowPlayingSourceSelection.reselect(current: activeBackend, probes: probes),
            let source = sources[chosen]
        else {
            activeBackend = nil
            apply(.idle)
            return
        }
        activeBackend = chosen
        subscription?.cancel()
        subscription = Task { [weak self] in
            for await update in source.updates {
                guard !Task.isCancelled else { return }
                self?.apply(update)
            }
            guard !Task.isCancelled else { return }
            await self?.backendEnded(chosen)
        }
    }

    private func backendEnded(_ backend: NowPlayingBackend) async {
        failed.insert(backend)
        activeBackend = nil
        apply(.idle)
        await selectAndSubscribe()
    }

    private func isEligible(_ backend: NowPlayingBackend) -> Bool {
        switch backend {
        case .directMediaRemote:
            return NowPlayingSourceSelection.directMediaRemoteEligible(
                osMajor: osVersion.major, osMinor: osVersion.minor
            )
        case .adapter, .appleScript:
            return true
        }
    }

    // MARK: State

    func apply(_ next: NowPlayingState) {
        state = next
        captureDate = now()
        if next.artworkData != decodedArtworkData {
            decodedArtworkData = next.artworkData
            refreshArtwork(next.artworkData)
        }
    }

    /// A new cover is decoded off the main actor (the decode costs up to 20 ms, which is a
    /// dropped frame in the peek's opening spring). The old cover is cleared at once, so the
    /// new title never sits beside the previous track's art, and the result is applied only if
    /// no newer cover replaced it meanwhile.
    private func refreshArtwork(_ data: Data?) {
        artworkTask?.cancel()
        artworkTask = nil
        artworkGeneration += 1
        artwork = nil
        accent = nil
        guard let data else { return }
        let generation = artworkGeneration
        artworkTask = Task { [weak self, artworkDecoder] in
            let decoded = await artworkDecoder.decode(data)
            guard let self, !Task.isCancelled, generation == self.artworkGeneration else { return }
            self.artwork = decoded.image
            self.accent = decoded.accent
        }
    }

    /// Resolves once the cover being decoded (if any) is applied or dropped. A test hook.
    func artworkSettled() async {
        await artworkTask?.value
    }

    /// Playback position at `date`, extrapolated from the last update.
    func elapsed(at date: Date) -> TimeInterval {
        NowPlayingLogic.interpolatedElapsed(state, sinceCapture: date.timeIntervalSince(captureDate))
    }

    func progress(at date: Date) -> Double {
        NowPlayingLogic.progress(state, sinceCapture: date.timeIntervalSince(captureDate))
    }

    /// Advance the faux bars one frame. A view calls this from its own clock (a
    /// `TimelineView`), so the store carries no timer.
    func advanceVisualizer(at date: Date) {
        bars = NowPlayingVisualizer.step(
            previous: bars,
            barCount: barCount,
            phase: date.timeIntervalSinceReferenceDate,
            isPlaying: state.isPlaying
        )
    }

    // MARK: Intents

    func togglePlayPause() { fire(.togglePlayPause) }
    func next() { fire(.next) }
    func previous() { fire(.previous) }

    /// Seek to an absolute position. The bar jumps immediately, the source confirms
    /// with its next update.
    func seek(to seconds: TimeInterval) {
        let target = Self.clampedSeekTarget(seconds, duration: state.duration)
        state.elapsed = target
        captureDate = now()
        guard let source = activeSource else { return }
        Task { await source.seek(to: target) }
    }

    func seek(toFraction fraction: Double) {
        guard fraction.isFinite, state.duration > 0 else { return }
        seek(to: min(1, max(0, fraction)) * state.duration)
    }

    /// Awaitable form of the intents, for callers that need to sequence on them.
    func perform(_ command: NowPlayingCommand) async {
        await activeSource?.send(command)
    }

    /// `[0, duration]`, or `[0, ∞)` when the duration is unknown. NaN becomes 0.
    static func clampedSeekTarget(_ seconds: TimeInterval, duration: TimeInterval) -> TimeInterval {
        guard seconds.isFinite else { return 0 }
        let floored = max(0, seconds)
        return duration > 0 ? min(floored, duration) : floored
    }

    private var activeSource: (any NowPlayingControllableSource)? {
        activeBackend.flatMap { sources[$0] }
    }

    private func fire(_ command: NowPlayingCommand) {
        guard let source = activeSource else { return }
        Task { await source.send(command) }
    }
}
