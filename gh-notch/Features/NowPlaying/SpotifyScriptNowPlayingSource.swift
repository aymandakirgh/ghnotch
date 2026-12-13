import Foundation

/// Result of one AppleScript execution.
enum AppleScriptOutcome: Equatable {
    case output(String)
    /// AppleScript error number. -1743 means the user denied Automation access.
    case failed(Int)
    /// No answer within the hard timeout. The first call to an app blocks on the
    /// Automation prompt until the user answers it.
    case timedOut

    static let notAuthorized = -1743
}

protocol AppleScriptRunning {
    func run(_ source: String) async -> AppleScriptOutcome
}

/// `NSAppleScript` on its own serial queue with a hard timeout. A blocked script
/// cannot be cancelled, so while one is outstanding further calls answer
/// `.timedOut` immediately instead of stacking up behind it.
final class NSAppleScriptRunner: AppleScriptRunning, @unchecked Sendable {
    private let queue = DispatchQueue(label: "company.gh.notch.applescript")
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var inFlight = false

    init(timeout: TimeInterval = 5) {
        self.timeout = timeout
    }

    func run(_ source: String) async -> AppleScriptOutcome {
        guard claim() else { return .timedOut }
        return await withCheckedContinuation { continuation in
            let gate = OutcomeGate(continuation)
            queue.async { [weak self] in
                var error: NSDictionary?
                let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
                self?.release()
                if let error {
                    let code = error[NSAppleScript.errorNumber] as? Int ?? -1
                    gate.resume(.failed(code))
                } else {
                    gate.resume(.output(result?.stringValue ?? ""))
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                gate.resume(.timedOut)
            }
        }
    }

    private func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if inFlight { return false }
        inFlight = true
        return true
    }

    private func release() {
        lock.lock()
        inFlight = false
        lock.unlock()
    }
}

private final class OutcomeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<AppleScriptOutcome, Never>?

    init(_ continuation: CheckedContinuation<AppleScriptOutcome, Never>) {
        self.continuation = continuation
    }

    func resume(_ outcome: AppleScriptOutcome) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: outcome)
    }
}

protocol ArtworkFetching {
    func data(for url: URL) async -> Data?
}

/// Downloads cover art once per URL and keeps it in memory.
final class URLSessionArtworkFetcher: ArtworkFetching {
    static let maxBytes = 8 * 1024 * 1024

    private let session: URLSession
    private let cache = NSCache<NSURL, NSData>()

    init(session: URLSession = .shared, countLimit: Int = 16) {
        self.session = session
        cache.countLimit = countLimit
    }

    /// Only Spotify's own image host over https. Anything else gets no artwork.
    static func isAllowed(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == "i.scdn.co"
    }

    func data(for url: URL) async -> Data? {
        guard Self.isAllowed(url) else { return nil }
        if let hit = cache.object(forKey: url as NSURL) { return hit as Data }
        guard
            let (data, response) = try? await session.data(for: URLRequest(url: url, timeoutInterval: 8)),
            (response as? HTTPURLResponse)?.statusCode == 200,
            !data.isEmpty, data.count <= Self.maxBytes
        else { return nil }
        cache.setObject(data as NSData, forKey: url as NSURL)
        return data
    }
}

/// Fallback now-playing for Spotify via AppleScript, polling. Nothing runs until the
/// user has enabled it: `probe()` only reports the setting and never touches
/// Spotify, because the first script call shows the Automation prompt and blocks.
final class SpotifyScriptNowPlayingSource: NowPlayingControllableSource {

    enum Failure: Equatable {
        case automationDenied
    }

    private let runner: AppleScriptRunning
    private let artwork: ArtworkFetching
    private let isEnabled: () -> Bool
    private let interval: TimeInterval
    private let sleep: (TimeInterval) async -> Void
    private let now: () -> Date
    private let lock = NSLock()
    private var recordedFailure: Failure?

    init(
        runner: AppleScriptRunning,
        artwork: ArtworkFetching,
        isEnabled: @escaping () -> Bool,
        interval: TimeInterval = 2,
        now: @escaping () -> Date = Date.init,
        sleep: @escaping (TimeInterval) async -> Void = { seconds in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        }
    ) {
        self.runner = runner
        self.artwork = artwork
        self.isEnabled = isEnabled
        self.interval = interval
        self.now = now
        self.sleep = sleep
    }

    var failure: Failure? {
        lock.lock()
        defer { lock.unlock() }
        return recordedFailure
    }

    func probe() async -> Bool {
        isEnabled() && failure == nil
    }

    var updates: AsyncStream<NowPlayingState> {
        AsyncStream { continuation in
            let task = Task { [weak self] in
                await self?.pollLoop(continuation)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func send(_ command: NowPlayingCommand) async {
        guard isEnabled() else { return }
        _ = await runner.run(SpotifyScriptLogic.script(for: command))
    }

    func seek(to seconds: TimeInterval) async {
        guard isEnabled() else { return }
        _ = await runner.run(SpotifyScriptLogic.seekScript(seconds: seconds))
    }

    private func pollLoop(_ continuation: AsyncStream<NowPlayingState>.Continuation) async {
        var published: NowPlayingState?
        var publishedAt = now()
        var artworkURL: URL?
        var artworkData: Data?

        while !Task.isCancelled && isEnabled() {
            let outcome = await runner.run(SpotifyScriptLogic.pollScript)
            switch outcome {
            case .failed(let code) where code == AppleScriptOutcome.notAuthorized:
                record(.automationDenied)
                return
            case .output(let text):
                let poll = SpotifyScriptLogic.parse(text)
                var next: NowPlayingState?
                switch poll {
                case .notRunning, .stopped:
                    artworkURL = nil
                    artworkData = nil
                    next = .idle
                case .track(let snapshot):
                    if snapshot.artworkURL != artworkURL {
                        artworkURL = snapshot.artworkURL
                        artworkData = nil
                        if let url = snapshot.artworkURL { artworkData = await artwork.data(for: url) }
                    }
                    next = snapshot.state(artworkData: artworkData)
                case .malformed:
                    break
                }
                if let next, SpotifyScriptLogic.shouldEmit(
                    previous: published, previousAt: publishedAt, next: next, now: now()
                ) {
                    published = next
                    publishedAt = now()
                    continuation.yield(next)
                }
            case .failed, .timedOut:
                break
            }
            await sleep(interval)
        }
    }

    private func record(_ failure: Failure) {
        lock.lock()
        recordedFailure = failure
        lock.unlock()
    }
}
