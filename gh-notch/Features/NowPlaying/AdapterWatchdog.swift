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

    /// `~/Library/Application Support/gh-notch/adapter-<app pid>.pids`. One file per app
    /// instance, so two running copies never overwrite each other's record.
    static func defaultPidFile(
        appPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        fileManager: FileManager = .default
    ) -> URL {
        let root = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return root.appendingPathComponent("gh-notch", isDirectory: true)
            .appendingPathComponent("adapter-\(appPID).pids")
    }

    /// `kill(pid, 0)`: EPERM still means the process exists.
    static func processIsAlive(_ pid: Int32) -> Bool {
        Foundation.kill(pid, 0) == 0 || errno == EPERM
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
    /// whatever holds an old number would be wrong. Entries whose app is still running, the
    /// current run's own included, belong to a live instance and are skipped.
    static func staleTargets(
        pidFileContents: String,
        currentAppPID: Int32,
        isAlive: (Int32) -> Bool = processIsAlive,
        commandLine: (Int32) -> String?,
        adapterScriptPath: String
    ) -> [Int32] {
        pidFileContents.split(whereSeparator: \.isNewline)
            .compactMap { parse(String($0)) }
            .filter { $0.app != currentAppPID && !isAlive($0.app) }
            .flatMap(\.pids)
            .filter { commandLine($0)?.contains(adapterScriptPath) == true }
    }

    /// Kill what a previous run left behind, then forget the files that held it. Looks at
    /// `pidFile` and its `adapter*.pids` siblings (older builds shared one `adapter.pids`).
    /// A file stays while it records a live app. Returns the pids signalled.
    @discardableResult
    static func sweepStale(
        pidFile: URL,
        adapterScriptPath: String,
        currentAppPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        isAlive: (Int32) -> Bool = processIsAlive,
        commandLine: (Int32) -> String? = processCommandLine,
        kill signal: (Int32) -> Void = { _ = Foundation.kill($0, SIGKILL) },
        fileManager: FileManager = .default
    ) -> [Int32] {
        var swept: [Int32] = []
        for file in candidateFiles(pidFile, fileManager: fileManager) {
            guard let data = fileManager.contents(atPath: file.path),
                  let text = String(data: data, encoding: .utf8) else { continue }
            let targets = staleTargets(
                pidFileContents: text,
                currentAppPID: currentAppPID,
                isAlive: isAlive,
                commandLine: commandLine,
                adapterScriptPath: adapterScriptPath
            )
            targets.forEach(signal)
            swept += targets
            let live = text.split(whereSeparator: \.isNewline).compactMap { parse(String($0)) }
                .contains { $0.app == currentAppPID || isAlive($0.app) }
            if !live { try? fileManager.removeItem(at: file) }
        }
        return swept
    }

    private static func candidateFiles(_ pidFile: URL, fileManager: FileManager) -> [URL] {
        let names = (try? fileManager.contentsOfDirectory(atPath: pidFile.deletingLastPathComponent().path)) ?? []
        let siblings = names.filter { $0.hasPrefix("adapter") && $0.hasSuffix(".pids") }
            .map { pidFile.deletingLastPathComponent().appendingPathComponent($0) }
        return siblings.contains(pidFile) ? siblings : [pidFile] + siblings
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
