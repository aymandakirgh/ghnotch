import Foundation

/// Typed-command history: newest first, bounded, consecutive duplicates
/// collapsed, plus an up/down cursor that returns to the live draft.
struct CommandHistory: Equatable {
    static let maxEntries = 50

    private(set) var entries: [String]
    /// `nil` = the live draft; otherwise an index into `entries`.
    private(set) var cursor: Int?
    private var draft = ""

    init(entries: [String] = []) {
        var clean: [String] = []
        for entry in entries {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != clean.last else { continue }
            clean.append(trimmed)
        }
        self.entries = Array(clean.prefix(CommandHistory.maxEntries))
    }

    /// Records a submitted command. Empty input and a repeat of the newest
    /// entry are ignored. Always resets navigation.
    mutating func add(_ command: String) {
        cursor = nil
        draft = ""
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != entries.first else { return }
        entries.insert(trimmed, at: 0)
        if entries.count > CommandHistory.maxEntries {
            entries.removeLast(entries.count - CommandHistory.maxEntries)
        }
    }

    /// Up arrow. `currentInput` is remembered as the draft on the first step.
    /// Returns the text to show, or `nil` when there is nothing older.
    mutating func previous(currentInput: String) -> String? {
        guard !entries.isEmpty else { return nil }
        if let cursor {
            let older = min(cursor + 1, entries.count - 1)
            self.cursor = older
            return entries[older]
        }
        draft = currentInput
        cursor = 0
        return entries[0]
    }

    /// Down arrow. Past the newest entry returns the saved draft; `nil` when
    /// already on the draft.
    mutating func next() -> String? {
        guard let cursor else { return nil }
        if cursor == 0 {
            self.cursor = nil
            return draft
        }
        self.cursor = cursor - 1
        return entries[cursor - 1]
    }

    mutating func resetNavigation() {
        cursor = nil
        draft = ""
    }
}

/// Persists `CommandHistory` entries as JSON in `UserDefaults`, only when
/// `persist` is on. Off means the stored copy is removed and the in-memory list is
/// dropped, and turning it on again starts empty: what was typed while it was off (or
/// before the user turned it off) can never be written to disk afterwards.
final class CommandHistoryStore {
    static let storageKey = "commandBar.history"
    /// Bumped whenever history is forgotten. Settings and the command bar can hold different
    /// stores, so a store that sees a new value drops its in-memory list instead of writing
    /// it back on the next submit.
    static let epochKey = "commandBar.history.epoch"

    private let defaults: UserDefaults
    private(set) var history: CommandHistory
    private var epoch: Int

    var persist: Bool {
        didSet {
            guard persist != oldValue else { return }
            Self.forget(in: defaults)
            epoch = defaults.integer(forKey: Self.epochKey)
            history = CommandHistory()
        }
    }

    /// Deletes the stored history and tells every live store to drop its copy.
    static func forget(in defaults: UserDefaults) {
        defaults.removeObject(forKey: storageKey)
        defaults.set(defaults.integer(forKey: epochKey) &+ 1, forKey: epochKey)
    }

    init(defaults: UserDefaults = .standard, persist: Bool = true) {
        self.defaults = defaults
        self.epoch = defaults.integer(forKey: Self.epochKey)
        self.persist = persist
        if persist,
           let data = defaults.data(forKey: Self.storageKey),
           let stored = try? JSONDecoder().decode([String].self, from: data) {
            history = CommandHistory(entries: stored)
        } else {
            history = CommandHistory()
            if !persist { defaults.removeObject(forKey: Self.storageKey) }
        }
    }

    func add(_ command: String) {
        dropIfForgotten()
        history.add(command)
        save()
    }

    func previous(currentInput: String) -> String? {
        dropIfForgotten()
        return history.previous(currentInput: currentInput)
    }

    func next() -> String? {
        dropIfForgotten()
        return history.next()
    }
    func resetNavigation() { history.resetNavigation() }

    func clear() {
        Self.forget(in: defaults)
        epoch = defaults.integer(forKey: Self.epochKey)
        history = CommandHistory()
    }

    private func dropIfForgotten() {
        let current = defaults.integer(forKey: Self.epochKey)
        guard current != epoch else { return }
        epoch = current
        history = CommandHistory()
    }

    private func save() {
        guard persist, let data = try? JSONEncoder().encode(history.entries) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
