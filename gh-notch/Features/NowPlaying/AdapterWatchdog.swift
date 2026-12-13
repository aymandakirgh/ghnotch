import Foundation

/// How the adapter is kept from outliving the app.
///
/// SIGKILL and crashes cannot be intercepted, so the stream is launched through a tiny
/// `/bin/sh` watchdog that polls the app's pid and kills perl when it is gone. perl stays
/// the process that talks to MediaRemote and keeps the app's stdout pipe. The watchdog
/// also records `app sh perl` pids in a file, so a later run can sweep what even the
/// watchdog failed to end (it was killed too).
enum AdapterWatchdog {

    static let shell = URL(fileURLWithPath: "/bin/sh")
    static let pollInterval = 1

    /// `$1` app pid, `$2` pid file, then perl's own arguments. The poller is a background
    /// subshell with its output closed: a leftover `sleep` holding the stream pipe would
    /// keep the app's reader waiting after perl exits. `wait` (not `kill -0`) notices perl
    /// ending, because a finished child stays a zombie until it is waited for.
    static let script = """
    app=$1; pidfile=$2; shift 2
    /usr/bin/perl "$@" &
    p=$!
    echo "$app $$ $p" > "$pidfile" 2>/dev/null
    ( while kill -0 "$app" 2>/dev/null; do sleep \(pollInterval); done; kill "$p" 2>/dev/null ) >/dev/null 2>&1 &
    w=$!
    trap 'kill "$p" "$w" 2>/dev/null; rm -f "$pidfile"; exit 143' TERM INT HUP
    wait "$p"
    st=$?
    kill "$w" 2>/dev/null
    rm -f "$pidfile"
    exit $st
    """

    static func arguments(appPID: Int32, pidFile: URL, perlArguments: [String]) -> [String] {
        ["-c", script, "gh-notch-adapter", String(appPID), pidFile.path] + perlArguments
    }

    /// `~/Library/Application Support/gh-notch/adapter.pids`
    static func defaultPidFile(fileManager: FileManager = .default) -> URL {
        let root = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return root.appendingPathComponent("gh-notch", isDirectory: true)
            .appendingPathComponent("adapter.pids")
    }

    // MARK: Stale sweep

    struct Entry: Equatable {
        let app: Int32
        let pids: [Int32]
    }

    /// `"<app> <sh> <perl>"`, or `nil` for anything else.
    static func parse(_ line: String) -> Entry? {
        let numbers = line.split(whereSeparator: \.isWhitespace).compactMap { Int32($0) }
        guard numbers.count == 3, numbers.allSatisfy({ $0 > 1 }) else { return nil }
        return Entry(app: numbers[0], pids: Array(numbers.dropFirst()))
    }

    /// The pids of a previous run that are still our adapter. A pid is only a target when
    /// its command line contains the bundled script path: pids are reused, and killing
    /// whatever holds an old number would be wrong. The current run's own entry is skipped.
    static func staleTargets(
        pidFileContents: String,
        currentAppPID: Int32,
        commandLine: (Int32) -> String?,
        adapterScriptPath: String
    ) -> [Int32] {
        pidFileContents.split(whereSeparator: \.isNewline)
            .compactMap { parse(String($0)) }
            .filter { $0.app != currentAppPID }
            .flatMap(\.pids)
            .filter { commandLine($0)?.contains(adapterScriptPath) == true }
    }

    /// Kill what a previous run left behind, then forget the file. Returns the pids signalled.
    @discardableResult
    static func sweepStale(
        pidFile: URL,
        adapterScriptPath: String,
        currentAppPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        commandLine: (Int32) -> String? = processCommandLine,
        kill signal: (Int32) -> Void = { _ = Foundation.kill($0, SIGKILL) },
        fileManager: FileManager = .default
    ) -> [Int32] {
        guard let data = fileManager.contents(atPath: pidFile.path),
              let text = String(data: data, encoding: .utf8) else { return [] }
        let targets = staleTargets(
            pidFileContents: text,
            currentAppPID: currentAppPID,
            commandLine: commandLine,
            adapterScriptPath: adapterScriptPath
        )
        targets.forEach(signal)
        let ours = text.split(whereSeparator: \.isNewline).compactMap { parse(String($0)) }
            .contains { $0.app == currentAppPID }
        if !ours { try? fileManager.removeItem(at: pidFile) }
        return targets
    }

    /// Full command line of `pid` via `ps`, `nil` when it does not exist.
    static func processCommandLine(_ pid: Int32) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-ww", "-p", String(pid), "-o", "command="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
