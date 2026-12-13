import Foundation

/// Absolute paths of the bundled adapter. The script takes absolute paths only.
struct AdapterPaths: Equatable {
    let script: URL
    let framework: URL

    /// `Contents/Resources/MediaRemoteAdapter/` inside the app bundle, or `nil` when
    /// the build skipped the adapter (no cmake), so selection falls back.
    static func bundled(in bundle: Bundle = .main, fileManager: FileManager = .default) -> AdapterPaths? {
        guard let resources = bundle.resourceURL?.appendingPathComponent("MediaRemoteAdapter", isDirectory: true) else {
            return nil
        }
        let paths = AdapterPaths(
            script: resources.appendingPathComponent("mediaremote-adapter.pl"),
            framework: resources.appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)
        )
        let present = fileManager.fileExists(atPath: paths.script.path)
            && fileManager.fileExists(atPath: paths.framework.path)
        return present ? paths : nil
    }
}

/// What a running `stream` process reports back.
enum AdapterStreamEvent: Equatable {
    case data(Data)
    /// The process ended. Terminal: nothing follows it.
    case exited(Int32)
}

/// Every adapter process this app has launched and not yet seen exit. Cancelling a
/// stream terminates its process asynchronously; on quit that is not fast enough, so
/// `terminateAll()` ends them synchronously and the adapter can never outlive the app.
final class AdapterProcessRegistry: @unchecked Sendable {
    static let shared = AdapterProcessRegistry()

    private let lock = NSLock()
    private var processes: [ObjectIdentifier: Process] = [:]

    func add(_ process: Process) {
        lock.lock()
        processes[ObjectIdentifier(process)] = process
        lock.unlock()
    }

    func remove(_ process: Process) {
        lock.lock()
        processes[ObjectIdentifier(process)] = nil
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return processes.count
    }

    func terminateAll() {
        lock.lock()
        let live = Array(processes.values)
        processes.removeAll()
        lock.unlock()
        for process in live where process.isRunning {
            process.terminate()
        }
    }
}

/// The only place that spawns processes, so `AdapterNowPlayingSource` can be tested
/// with a fake and no test ever launches perl.
protocol AdapterTransport {
    /// Run a short-lived adapter command (`get`, `send`, `seek`). The exit status, or
    /// `nil` when it could not launch or exceeded `timeout`.
    func run(_ arguments: [String], timeout: TimeInterval) async -> Int32?
    /// Launch `stream` and report its output. Cancelling the consumer terminates it.
    func stream(_ arguments: [String]) -> AsyncStream<AdapterStreamEvent>
    /// End adapter processes a previous run left behind (SIGKILL, crash).
    func sweepStale()
}

extension AdapterTransport {
    func sweepStale() {}
}

/// `/usr/bin/perl <script> <framework> <args...>`. perl is an Apple platform binary,
/// which is why mediaremoted lets it read now-playing data on macOS 15.4+.
struct ProcessAdapterTransport: AdapterTransport {
    static let perl = URL(fileURLWithPath: "/usr/bin/perl")

    let paths: AdapterPaths
    var pidFile: URL = AdapterWatchdog.defaultPidFile()

    func sweepStale() {
        AdapterWatchdog.sweepStale(pidFile: pidFile, adapterScriptPath: paths.script.path)
    }

    private func makeProcess(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = Self.perl
        process.arguments = [paths.script.path, paths.framework.path] + arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }

    /// The long-lived stream runs under the watchdog so it cannot outlive the app.
    private func makeWatchedProcess(_ arguments: [String]) -> Process {
        let process = makeProcess(arguments)
        try? FileManager.default.createDirectory(
            at: pidFile.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        process.executableURL = AdapterWatchdog.shell
        process.arguments = AdapterWatchdog.arguments(
            appPID: ProcessInfo.processInfo.processIdentifier,
            pidFile: pidFile,
            perlArguments: [paths.script.path, paths.framework.path] + arguments
        )
        return process
    }

    func run(_ arguments: [String], timeout: TimeInterval) async -> Int32? {
        let process = makeProcess(arguments)
        process.standardOutput = FileHandle.nullDevice
        return await withCheckedContinuation { continuation in
            let gate = OneShot(continuation)
            process.terminationHandler = { finished in
                AdapterProcessRegistry.shared.remove(finished)
                gate.resume(finished.terminationReason == .exit ? finished.terminationStatus : nil)
            }
            do {
                AdapterProcessRegistry.shared.add(process)
                try process.run()
            } catch {
                AdapterProcessRegistry.shared.remove(process)
                gate.resume(nil)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
                gate.resume(nil)
            }
        }
    }

    func stream(_ arguments: [String]) -> AsyncStream<AdapterStreamEvent> {
        AsyncStream { continuation in
            let process = makeWatchedProcess(arguments)
            let pipe = Pipe()
            process.standardOutput = pipe
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if !chunk.isEmpty { continuation.yield(.data(chunk)) }
            }
            process.terminationHandler = { finished in
                AdapterProcessRegistry.shared.remove(finished)
                pipe.fileHandleForReading.readabilityHandler = nil
                // Drain what the handler had not delivered yet.
                if let rest = try? pipe.fileHandleForReading.readToEnd(), !rest.isEmpty {
                    continuation.yield(.data(rest))
                }
                let status = finished.terminationReason == .exit ? finished.terminationStatus : -1
                continuation.yield(.exited(status))
                continuation.finish()
            }
            continuation.onTermination = { _ in
                if process.isRunning { process.terminate() }
            }
            do {
                AdapterProcessRegistry.shared.add(process)
                try process.run()
            } catch {
                AdapterProcessRegistry.shared.remove(process)
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.yield(.exited(-1))
                continuation.finish()
            }
        }
    }
}

/// Resumes a continuation at most once (exit and timeout race each other).
private final class OneShot: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Int32?, Never>?

    init(_ continuation: CheckedContinuation<Int32?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Int32?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
