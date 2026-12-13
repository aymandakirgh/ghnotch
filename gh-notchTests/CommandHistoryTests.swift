import XCTest
@testable import gh_notch

final class CommandHistoryTests: XCTestCase {

    private func makeDefaults() -> UserDefaults {
        UserDefaults(suiteName: UUID().uuidString) ?? .standard
    }

    func testNewestFirstAndDuplicatesCollapsed() {
        var history = CommandHistory()
        history.add("a")
        history.add("b")
        history.add("b")
        history.add("a")
        XCTAssertEqual(history.entries, ["a", "b", "a"])
    }

    func testEmptyAndWhitespaceIgnored() {
        var history = CommandHistory()
        history.add("")
        history.add("  \n ")
        XCTAssertTrue(history.entries.isEmpty)
    }

    func testBoundedAt50() {
        var history = CommandHistory()
        for index in 0..<80 { history.add("cmd \(index)") }
        XCTAssertEqual(history.entries.count, 50)
        XCTAssertEqual(history.entries.first, "cmd 79")
        XCTAssertEqual(history.entries.last, "cmd 30")
    }

    func testNavigationReturnsToDraft() {
        var history = CommandHistory(entries: ["c", "b", "a"])
        XCTAssertEqual(history.previous(currentInput: "draft"), "c")
        XCTAssertEqual(history.previous(currentInput: "c"), "b")
        XCTAssertEqual(history.previous(currentInput: "b"), "a")
        XCTAssertEqual(history.previous(currentInput: "a"), "a")
        XCTAssertEqual(history.next(), "b")
        XCTAssertEqual(history.next(), "c")
        XCTAssertEqual(history.next(), "draft")
        XCTAssertNil(history.next())
    }

    func testPreviousOnEmptyHistoryIsNil() {
        var history = CommandHistory()
        XCTAssertNil(history.previous(currentInput: "x"))
    }

    func testAddResetsNavigation() {
        var history = CommandHistory(entries: ["a"])
        _ = history.previous(currentInput: "")
        history.add("b")
        XCTAssertNil(history.cursor)
        XCTAssertEqual(history.previous(currentInput: ""), "b")
    }

    func testPersistenceRoundTrip() {
        let defaults = makeDefaults()
        let first = CommandHistoryStore(defaults: defaults, persist: true)
        first.add("one")
        first.add("two")
        let second = CommandHistoryStore(defaults: defaults, persist: true)
        XCTAssertEqual(second.history.entries, ["two", "one"])
    }

    func testPersistOffKeepsMemoryOnlyAndClearsStoredCopy() {
        let defaults = makeDefaults()
        let store = CommandHistoryStore(defaults: defaults, persist: true)
        store.add("secret")
        XCTAssertNotNil(defaults.data(forKey: CommandHistoryStore.storageKey))
        store.persist = false
        XCTAssertNil(defaults.data(forKey: CommandHistoryStore.storageKey))
        store.add("memory only")
        XCTAssertNil(defaults.data(forKey: CommandHistoryStore.storageKey))
        XCTAssertEqual(store.history.entries, ["memory only"])
        XCTAssertEqual(CommandHistoryStore(defaults: defaults, persist: true).history.entries, [])
    }

    func testTogglingOffAndOnNeverWritesWhatWasTypedWhileOff() throws {
        let defaults = makeDefaults()
        let store = CommandHistoryStore(defaults: defaults, persist: true)
        store.add("2+2")
        store.persist = false
        XCTAssertTrue(store.history.entries.isEmpty)
        store.add("my private query typed while history is off")
        store.persist = true
        XCTAssertTrue(store.history.entries.isEmpty)
        store.add("hello")
        let data = try XCTUnwrap(defaults.data(forKey: CommandHistoryStore.storageKey))
        XCTAssertEqual(try JSONDecoder().decode([String].self, from: data), ["hello"])
    }

    func testPersistHistorySettingDefaultsToTrue() {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, secrets: InMemorySecretStore())
        XCTAssertTrue(settings.persistHistory)
        settings.persistHistory = false
        settings.save()
        let reloaded = SettingsStore(defaults: defaults, secrets: InMemorySecretStore())
        XCTAssertFalse(reloaded.persistHistory)
        XCTAssertFalse(reloaded.makeHistoryStore().persist)
    }

    func testTurningPersistenceOffDeletesStoredHistoryImmediately() {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, secrets: InMemorySecretStore())
        let store = settings.makeHistoryStore()
        store.add("12 * 8")
        XCTAssertNotNil(defaults.data(forKey: CommandHistoryStore.storageKey))

        settings.persistHistory = false
        settings.savePersistHistory()

        XCTAssertNil(defaults.data(forKey: CommandHistoryStore.storageKey))
        XCTAssertNil(settings.makeHistoryStore().previous(currentInput: ""))
    }

    /// The Settings window and the command bar hold different stores. Flipping the toggle
    /// off and on again with no submit in between must still forget what was typed before.
    func testSettingsToggleOffAndOnForgetsTheLiveStoreWithoutASubmit() {
        let defaults = makeDefaults()
        let barSettings = SettingsStore(defaults: defaults, secrets: InMemorySecretStore())
        let bar = barSettings.makeHistoryStore()
        bar.add("my bank pin is 1234")

        let window = SettingsStore(defaults: defaults, secrets: InMemorySecretStore())
        window.persistHistory = false
        window.savePersistHistory()
        window.persistHistory = true
        window.savePersistHistory()

        XCTAssertNil(bar.previous(currentInput: ""), "Up must not offer a forgotten command")
        bar.persist = true
        bar.add("hello")

        let data = defaults.data(forKey: CommandHistoryStore.storageKey)
        let stored = data.flatMap { try? JSONDecoder().decode([String].self, from: $0) }
        XCTAssertEqual(stored, ["hello"])
    }
}
