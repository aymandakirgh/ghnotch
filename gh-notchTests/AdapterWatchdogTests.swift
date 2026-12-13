@testable import gh_notch
import XCTest

final class AdapterWatchdogTests: XCTestCase {

    private let script = "/App/Contents/Resources/MediaRemoteAdapter/mediaremote-adapter.pl"

    func testParseNeedsThreePlausiblePids() {
        XCTAssertEqual(AdapterWatchdog.parse("100 200 300"), .init(app: 100, pids: [200, 300]))
        XCTAssertNil(AdapterWatchdog.parse("100 200"))
        XCTAssertNil(AdapterWatchdog.parse("100 200 abc"))
        // pid 1 is never ours to signal
        XCTAssertNil(AdapterWatchdog.parse("100 1 300"))
        XCTAssertNil(AdapterWatchdog.parse(""))
    }

    func testOnlyPidsWhoseCommandLineIsOurAdapterAreTargets() {
        let lines = ["100 200 300", "101 201 301"].joined(separator: "\n")
        let commands: [Int32: String] = [
            200: "/bin/sh -c ... \(script) fw stream",
            300: "/usr/bin/perl \(script) fw stream",
            201: "/usr/bin/vim notes.txt",   // pid reused by something else
            301: "/usr/bin/perl /other/mediaremote-adapter.pl fw stream" // another install
        ]
        let targets = AdapterWatchdog.staleTargets(
            pidFileContents: lines, currentAppPID: 999, isAlive: { _ in false },
            commandLine: { commands[$0] }, adapterScriptPath: script
        )
        XCTAssertEqual(targets, [200, 300])
    }

    func testTheCurrentRunsOwnEntryIsLeftAlone() {
        let targets = AdapterWatchdog.staleTargets(
            pidFileContents: "100 200 300", currentAppPID: 100,
            commandLine: { _ in "perl \(script)" }, adapterScriptPath: script
        )
        XCTAssertTrue(targets.isEmpty)
    }

    func testDeadPidsAreSkipped() {
        let targets = AdapterWatchdog.staleTargets(
            pidFileContents: "100 200 300", currentAppPID: 999, isAlive: { _ in false },
            commandLine: { _ in nil }, adapterScriptPath: script
        )
        XCTAssertTrue(targets.isEmpty)
    }

    func testAnEntryWhoseAppIsStillRunningIsNeverTargeted() {
        let lines = ["100 200 300", "101 201 301"].joined(separator: "\n")
        let targets = AdapterWatchdog.staleTargets(
            pidFileContents: lines, currentAppPID: 999, isAlive: { $0 == 100 },
            commandLine: { _ in "perl \(script)" }, adapterScriptPath: script
        )
        XCTAssertEqual(targets, [201, 301])
    }

    private func scratchDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testSweepSignalsTargetsAndRemovesTheFile() throws {
        let file = try scratchDirectory().appendingPathComponent("adapter-100.pids")
        try "100 200 300\n".write(to: file, atomically: true, encoding: .utf8)
        var signalled: [Int32] = []
        let result = AdapterWatchdog.sweepStale(
            pidFile: file, adapterScriptPath: script, currentAppPID: 999, isAlive: { _ in false },
            commandLine: { _ in "perl \(script)" }, kill: { signalled.append($0) }
        )
        XCTAssertEqual(result, [200, 300])
        XCTAssertEqual(signalled, [200, 300])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testTwoLiveInstancesDoNotKillEachOther() throws {
        let dir = try scratchDirectory()
        let mine = dir.appendingPathComponent("adapter-999.pids")
        let other = dir.appendingPathComponent("adapter-100.pids")
        let dead = dir.appendingPathComponent("adapter-50.pids")
        try "999 998 997\n".write(to: mine, atomically: true, encoding: .utf8)
        try "100 200 300\n".write(to: other, atomically: true, encoding: .utf8)
        try "50 60 70\n".write(to: dead, atomically: true, encoding: .utf8)
        var signalled: [Int32] = []
        _ = AdapterWatchdog.sweepStale(
            pidFile: mine, adapterScriptPath: script, currentAppPID: 999, isAlive: { $0 == 100 || $0 == 999 },
            commandLine: { _ in "perl \(script)" }, kill: { signalled.append($0) }
        )
        XCTAssertEqual(signalled, [60, 70])
        XCTAssertTrue(FileManager.default.fileExists(atPath: mine.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dead.path))
    }

    func testEachAppGetsItsOwnPidFile() {
        XCTAssertNotEqual(AdapterWatchdog.defaultPidFile(appPID: 1234), AdapterWatchdog.defaultPidFile(appPID: 1235))
    }

    func testSweepWithoutAFileDoesNothing() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString)")
        XCTAssertTrue(AdapterWatchdog.sweepStale(pidFile: file, adapterScriptPath: script).isEmpty)
    }

    /// Real shell, real perl (a sleep, not the adapter): the app pid is dead, so the
    /// watchdog must end perl and itself within a few polls.
    func testWatchdogKillsPerlWhenTheAppIsGone() throws {
        let dead = Process()
        dead.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try dead.run()
        dead.waitUntilExit()
        let pidFile = FileManager.default.temporaryDirectory.appendingPathComponent("wd-\(UUID().uuidString).pids")

        let watchdog = Process()
        watchdog.executableURL = AdapterWatchdog.shell
        watchdog.arguments = AdapterWatchdog.arguments(
            appPID: dead.processIdentifier, pidFile: pidFile, perlArguments: ["-e", "sleep 60"]
        )
        let started = Date()
        try watchdog.run()
        watchdog.waitUntilExit()
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pidFile.path))
    }
}
