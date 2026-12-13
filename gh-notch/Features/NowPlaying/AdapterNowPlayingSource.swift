import Foundation

/// Now-playing via the bundled mediaremote-adapter (BSD-3-Clause), the only route
/// that still reads other apps' sessions on macOS 15.4 and later.
///
/// Restart policy: a `stream` that exits is not relaunched here. The stream finishes,
/// `lastExitStatus` records why, and `NowPlayingStore` drops to the next backend. A
/// relaunch loop against a blocked adapter would spin a perl process forever.
final class AdapterNowPlayingSource: NowPlayingControllableSource {

    static let probeTimeout: TimeInterval = 3
    static let commandTimeout: TimeInterval = 3

    private let transport: AdapterTransport
    private let now: () -> Date
    private let lock = NSLock()
    private var exitStatus: Int32?

    init(transport: AdapterTransport, now: @escaping () -> Date = Date.init) {
        self.transport = transport
        self.now = now
    }

    /// Exit status of the last `stream` process, `nil` while it runs or before launch.
    var lastExitStatus: Int32? {
        lock.lock()
        defer { lock.unlock() }
        return exitStatus
    }

    /// `get` exiting 0 is the probe. `test` is not used here: it starts a fake
    /// playing client that can show up as now playing.
    func probe() async -> Bool {
        // First thing on every store start: a previous run may have been killed outright.
        transport.sweepStale()
        return await transport.run(["get"], timeout: Self.probeTimeout) == 0
    }

    var updates: AsyncStream<NowPlayingState> {
        let transport = self.transport
        let clock = now
        return AsyncStream { continuation in
            let task = Task { [weak self] in
                // Launched on first consumption, ended when the consumer cancels.
                let events = transport.stream(["stream", "--micros"])
                var buffer = AdapterLineBuffer()
                var merged: [String: Any] = [:]
                for await event in events {
                    switch event {
                    case .data(let chunk):
                        for line in buffer.append(chunk) {
                            guard let update = AdapterStreamLogic.parse(line: line) else { continue }
                            merged = AdapterStreamLogic.merge(previous: merged, update: update)
                            continuation.yield(AdapterStreamLogic.state(from: merged, now: clock()))
                        }
                    case .exited(let status):
                        self?.record(status)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func send(_ command: NowPlayingCommand) async {
        _ = await transport.run(["send", String(command.mediaRemoteID)], timeout: Self.commandTimeout)
    }

    func seek(to seconds: TimeInterval) async {
        let micros = AdapterStreamLogic.microseconds(fromSeconds: seconds)
        _ = await transport.run(["seek", String(micros)], timeout: Self.commandTimeout)
    }

    private func record(_ status: Int32) {
        lock.lock()
        exitStatus = status
        lock.unlock()
    }
}
