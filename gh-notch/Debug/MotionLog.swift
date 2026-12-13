#if DEBUG
import Foundation
import QuartzCore

/// DEBUG-only frame recorder for motion tuning. Inert unless the env var
/// `GHNOTCH_MOTION_LOG=<path>` is set: `isEnabled` is a once-initialised
/// static, so call sites cost one branch when it is absent. Release builds
/// do not contain this file's code at all.
///
/// Lines are JSONL: `{"t":<CACurrentMediaTime>,"ch":"<channel>","v":[..]}` for
/// sampled values and `{"t":..,"ev":"<name>"}` for discrete events. Writes are
/// buffered and happen on a utility queue, never on the main thread.
enum MotionLog {

    static let isEnabled: Bool = writer != nil

    private static let writer: Writer? = {
        guard let path = ProcessInfo.processInfo.environment["GHNOTCH_MOTION_LOG"], !path.isEmpty else {
            return nil
        }
        return Writer(path: path)
    }()

    /// Record one sample of a named channel.
    static func sample(_ channel: String, _ values: [Double]) {
        guard let writer else { return }
        let joined = values.map { String(format: "%.4f", $0) }.joined(separator: ",")
        writer.append("{\"t\":\(timestamp()),\"ch\":\"\(channel)\",\"v\":[\(joined)]}")
    }

    /// Record a discrete event (state change, demo step).
    static func event(_ name: String) {
        guard let writer else { return }
        writer.append("{\"t\":\(timestamp()),\"ev\":\"\(name)\"}")
    }

    /// Block until everything buffered so far is on disk (call on terminate).
    static func flush() {
        writer?.flushSync()
    }

    private static func timestamp() -> String {
        String(format: "%.6f", CACurrentMediaTime())
    }

    private final class Writer: @unchecked Sendable {
        private let queue = DispatchQueue(label: "company.gh.notch.motionlog", qos: .utility)
        private let lock = NSLock()
        private var buffer: [String] = []
        private var flushScheduled = false
        private let handle: FileHandle?

        init(path: String) {
            FileManager.default.createFile(atPath: path, contents: nil)
            handle = FileHandle(forWritingAtPath: path)
        }

        func append(_ line: String) {
            lock.lock()
            buffer.append(line)
            let schedule = !flushScheduled
            flushScheduled = true
            lock.unlock()
            if schedule {
                queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.drain() }
            }
        }

        func flushSync() {
            queue.sync { drain() }
        }

        private func drain() {
            lock.lock()
            let lines = buffer
            buffer.removeAll(keepingCapacity: true)
            flushScheduled = false
            lock.unlock()
            guard !lines.isEmpty, let data = (lines.joined(separator: "\n") + "\n").data(using: .utf8) else { return }
            do {
                try handle?.seekToEnd()
                try handle?.write(contentsOf: data)
            } catch {
                // Debug tooling: a failed write just loses samples.
            }
        }
    }
}
#endif
