//! Typed-command history. Port of `CommandHistory` and `CommandHistoryStore`
//! (gh-notch/Features/CommandBar/CommandHistory.swift), tested on `fixtures/history.json`.
//!
//! Two privacy rules the Mac app got wrong at first, kept here on purpose:
//! 1. Turning persistence off drops the in-memory list too, so nothing typed while it was off can
//!    be written once it is switched on again.
//! 2. Every live store (the command bar and Settings may each hold one) shares one
//!    [`HistoryStorage`]. Forgetting bumps its epoch; a store that sees a newer epoch drops its
//!    list before it shows, navigates or saves anything. The epoch check and the file write sit
//!    under one lock, so a late save can never land after a forget.

use std::fs;
use std::io;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};

use unicode_normalization::UnicodeNormalization;

use crate::settings::atomic_write;

/// Swift's `String ==`: canonically equivalent strings ("e\u{301}" and "\u{e9}") are equal.
fn same(a: &str, b: &str) -> bool {
    a == b || a.nfc().eq(b.nfc())
}

pub const MAX_ENTRIES: usize = 50;

/// Newest first, bounded, consecutive duplicates collapsed, with an Up/Down cursor that returns
/// to the live draft.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CommandHistory {
    entries: Vec<String>,
    /// `None` is the live draft; otherwise an index into `entries`.
    cursor: Option<usize>,
    draft: String,
}

impl CommandHistory {
    pub fn new(entries: impl IntoIterator<Item = String>) -> Self {
        let mut clean: Vec<String> = Vec::new();
        for entry in entries {
            let trimmed = entry.trim();
            if trimmed.is_empty() || clean.last().is_some_and(|last| same(last, trimmed)) {
                continue;
            }
            clean.push(trimmed.to_string());
        }
        clean.truncate(MAX_ENTRIES);
        Self { entries: clean, cursor: None, draft: String::new() }
    }

    pub fn entries(&self) -> &[String] {
        &self.entries
    }

    pub fn cursor(&self) -> Option<usize> {
        self.cursor
    }

    /// Records a submitted command. Blank input and a repeat of the newest entry are ignored.
    /// Always resets navigation.
    pub fn add(&mut self, command: &str) {
        self.reset_navigation();
        let trimmed = command.trim();
        if trimmed.is_empty() || self.entries.first().is_some_and(|first| same(first, trimmed)) {
            return;
        }
        self.entries.insert(0, trimmed.to_string());
        self.entries.truncate(MAX_ENTRIES);
    }

    /// Up arrow. `current_input` is remembered as the draft on the first step. `None` when there
    /// is nothing older.
    pub fn previous(&mut self, current_input: &str) -> Option<String> {
        if self.entries.is_empty() {
            return None;
        }
        match self.cursor {
            Some(cursor) => {
                let older = (cursor + 1).min(self.entries.len() - 1);
                self.cursor = Some(older);
                Some(self.entries[older].clone())
            }
            None => {
                self.draft = current_input.to_string();
                self.cursor = Some(0);
                Some(self.entries[0].clone())
            }
        }
    }

    /// Down arrow. Past the newest entry returns the saved draft; `None` when already on it.
    pub fn next(&mut self) -> Option<String> {
        let cursor = self.cursor?;
        if cursor == 0 {
            self.cursor = None;
            return Some(self.draft.clone());
        }
        self.cursor = Some(cursor - 1);
        Some(self.entries[cursor - 1].clone())
    }

    pub fn reset_navigation(&mut self) {
        self.cursor = None;
        self.draft.clear();
    }
}

struct StorageInner {
    /// `history.json` in the app data dir. `None` keeps nothing on disk at all.
    path: Option<PathBuf>,
    epoch: AtomicU64,
    /// Serialises file writes against forgets.
    lock: Mutex<()>,
}

/// The shared half of the store: the file and the epoch. Clone it into every store.
#[derive(Clone)]
pub struct HistoryStorage {
    inner: Arc<StorageInner>,
}

impl HistoryStorage {
    pub fn new(path: Option<PathBuf>) -> Self {
        Self { inner: Arc::new(StorageInner { path, epoch: AtomicU64::new(0), lock: Mutex::new(()) }) }
    }

    pub fn epoch(&self) -> u64 {
        self.inner.epoch.load(Ordering::SeqCst)
    }

    fn guard(&self) -> MutexGuard<'_, ()> {
        self.inner.lock.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// The stored list, or `None` when the file is absent or unreadable.
    pub fn read(&self) -> Option<Vec<String>> {
        let _guard = self.guard();
        let bytes = fs::read(self.inner.path.as_ref()?).ok()?;
        serde_json::from_slice(&bytes).ok()
    }

    /// Deletes the stored history and tells every live store to drop its copy.
    pub fn forget(&self) {
        let _guard = self.guard();
        self.remove_file();
        self.inner.epoch.fetch_add(1, Ordering::SeqCst);
    }

    /// Removes the file without touching the epoch (a store opened with persistence off).
    fn remove_stored(&self) {
        let _guard = self.guard();
        self.remove_file();
    }

    fn remove_file(&self) {
        if let Some(path) = &self.inner.path {
            // A missing file is the goal; any other failure is retried by the next forget.
            let _ = fs::remove_file(path);
        }
    }

    /// Writes only when `epoch` is still current, checked under the same lock as the write.
    fn save_if_current(&self, epoch: u64, entries: &[String]) -> io::Result<()> {
        let _guard = self.guard();
        if self.epoch() != epoch {
            return Ok(());
        }
        let Some(path) = &self.inner.path else { return Ok(()) };
        let bytes = serde_json::to_vec(entries).map_err(io::Error::other)?;
        atomic_write(path, &bytes)
    }
}

/// One live view of the history. Persists to the storage only while `persist` is on.
pub struct HistoryStore {
    storage: HistoryStorage,
    history: CommandHistory,
    epoch: u64,
    persist: bool,
}

impl HistoryStore {
    pub fn open(storage: HistoryStorage, persist: bool) -> Self {
        let epoch = storage.epoch();
        let history = if persist {
            storage.read().map(CommandHistory::new).unwrap_or_default()
        } else {
            storage.remove_stored();
            CommandHistory::default()
        };
        Self { storage, history, epoch, persist }
    }

    pub fn persist(&self) -> bool {
        self.persist
    }

    /// Flipping the toggle forgets everything for every live store, in both directions, and the
    /// list starts empty afterwards.
    pub fn set_persist(&mut self, persist: bool) {
        if persist == self.persist {
            return;
        }
        self.persist = persist;
        self.storage.forget();
        self.epoch = self.storage.epoch();
        self.history = CommandHistory::default();
    }

    /// Entries as the user should see them right now (after the epoch check).
    pub fn entries(&mut self) -> &[String] {
        self.drop_if_forgotten();
        self.history.entries()
    }

    pub fn add(&mut self, command: &str) -> io::Result<()> {
        self.drop_if_forgotten();
        self.history.add(command);
        self.save()
    }

    pub fn previous(&mut self, current_input: &str) -> Option<String> {
        self.drop_if_forgotten();
        self.history.previous(current_input)
    }

    pub fn next(&mut self) -> Option<String> {
        self.drop_if_forgotten();
        self.history.next()
    }

    pub fn reset_navigation(&mut self) {
        self.history.reset_navigation();
    }

    /// Clear history button: forgets for every live store.
    pub fn clear(&mut self) {
        self.storage.forget();
        self.epoch = self.storage.epoch();
        self.history = CommandHistory::default();
    }

    fn drop_if_forgotten(&mut self) {
        let current = self.storage.epoch();
        if current != self.epoch {
            self.epoch = current;
            self.history = CommandHistory::default();
        }
    }

    fn save(&self) -> io::Result<()> {
        if !self.persist {
            return Ok(());
        }
        self.storage.save_if_current(self.epoch, self.history.entries())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;
    use std::collections::HashMap;
    use std::path::Path;
    use std::sync::atomic::AtomicUsize;

    static COUNTER: AtomicUsize = AtomicUsize::new(0);

    /// A fresh directory per test, removed on drop.
    struct TempDir(PathBuf);
    impl TempDir {
        fn new() -> Self {
            let n = COUNTER.fetch_add(1, Ordering::SeqCst);
            let dir = std::env::temp_dir().join(format!("ghn-history-{}-{n}", std::process::id()));
            fs::create_dir_all(&dir).unwrap();
            Self(dir)
        }
        fn file(&self) -> PathBuf {
            self.0.join("history.json")
        }
    }
    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn strings(v: &Value) -> Vec<String> {
        v.as_array().unwrap().iter().map(|s| s.as_str().unwrap().to_string()).collect()
    }

    fn opt_string(v: &Value) -> Option<String> {
        v.as_str().map(str::to_string)
    }

    fn on_disk(path: &Path) -> Option<Vec<String>> {
        serde_json::from_slice(&fs::read(path).ok()?).ok()
    }

    fn fixture() -> Value {
        serde_json::from_str(include_str!("../../../../fixtures/history.json")).unwrap()
    }

    #[test]
    fn fixture_max_entries_matches() {
        assert_eq!(fixture()["maxEntries"].as_u64().unwrap() as usize, MAX_ENTRIES);
    }

    #[test]
    fn fixture_cases() {
        let fixture = fixture();
        let cases = fixture["cases"].as_array().unwrap();
        assert!(!cases.is_empty());
        for case in cases {
            let name = case["name"].as_str().unwrap();
            let mut history = CommandHistory::new(strings(&case["initialEntries"]));
            for (i, step) in case["steps"].as_array().unwrap().iter().enumerate() {
                let ctx = format!("{name} step {i}");
                let result = match step["op"].as_str().unwrap() {
                    "init" => None,
                    "add" => {
                        history.add(step["value"].as_str().unwrap());
                        None
                    }
                    "previous" => history.previous(step["value"].as_str().unwrap()),
                    "next" => history.next(),
                    "reset" => {
                        history.reset_navigation();
                        None
                    }
                    other => panic!("{ctx}: unknown op {other}"),
                };
                if step.get("result").is_some() {
                    assert_eq!(result, opt_string(&step["result"]), "{ctx}: result");
                }
                assert_eq!(history.entries(), strings(&step["entries"]), "{ctx}: entries");
                assert_eq!(history.cursor().map(|c| c as u64), step["cursor"].as_u64(), "{ctx}: cursor");
            }
        }
    }

    #[test]
    fn fixture_privacy_sequences() {
        let fixture = fixture();
        let sequences = fixture["privacy"].as_array().unwrap();
        assert!(sequences.len() >= 10);
        for seq in sequences {
            let name = seq["name"].as_str().unwrap();
            let dir = TempDir::new();
            let storage = HistoryStorage::new(Some(dir.file()));
            let mut stores: HashMap<String, HistoryStore> = HashMap::new();
            for (i, step) in seq["steps"].as_array().unwrap().iter().enumerate() {
                let ctx = format!("{name} step {i} ({})", step["op"]);
                let id = step["store"].as_str().map(str::to_string);
                let result = match step["op"].as_str().unwrap() {
                    "open" => {
                        let persist = step["persist"].as_bool().unwrap();
                        stores.insert(id.clone().unwrap(), HistoryStore::open(storage.clone(), persist));
                        None
                    }
                    "add" => {
                        stores.get_mut(id.as_deref().unwrap()).unwrap().add(step["value"].as_str().unwrap()).unwrap();
                        None
                    }
                    "previous" => stores.get_mut(id.as_deref().unwrap()).unwrap().previous(step["input"].as_str().unwrap()),
                    "next" => stores.get_mut(id.as_deref().unwrap()).unwrap().next(),
                    "setPersist" => {
                        stores.get_mut(id.as_deref().unwrap()).unwrap().set_persist(step["value"].as_bool().unwrap());
                        None
                    }
                    "clear" => {
                        stores.get_mut(id.as_deref().unwrap()).unwrap().clear();
                        None
                    }
                    "forget" => {
                        storage.forget();
                        None
                    }
                    other => panic!("{ctx}: unknown op {other}"),
                };
                if step.get("result").is_some() {
                    assert_eq!(result, opt_string(&step["result"]), "{ctx}: result");
                }
                if let (Some(id), Some(entries)) = (id.as_deref(), step.get("entries")) {
                    assert_eq!(stores.get_mut(id).unwrap().entries(), strings(entries), "{ctx}: entries");
                }
                if step.get("stored").is_some() {
                    let expected = if step["stored"].is_null() { None } else { Some(strings(&step["stored"])) };
                    assert_eq!(on_disk(&dir.file()), expected, "{ctx}: stored");
                }
            }
        }
    }

    // The three privacy tests of ARCHITECTURE 3.2.

    #[test]
    fn toggle_off_removes_the_file_before_the_call_returns() {
        let dir = TempDir::new();
        let mut store = HistoryStore::open(HistoryStorage::new(Some(dir.file())), true);
        store.add("secret").unwrap();
        assert!(dir.file().exists());
        store.set_persist(false);
        assert!(!dir.file().exists());
    }

    #[test]
    fn after_toggle_off_then_on_the_old_entries_never_reappear() {
        let dir = TempDir::new();
        let storage = HistoryStorage::new(Some(dir.file()));
        let mut store = HistoryStore::open(storage.clone(), true);
        store.add("before").unwrap();
        store.set_persist(false);
        store.add("typed while off").unwrap();
        assert!(!dir.file().exists(), "nothing is written while off");
        store.set_persist(true);
        assert!(store.entries().is_empty());
        store.add("after").unwrap();
        assert_eq!(on_disk(&dir.file()), Some(vec!["after".to_string()]));
        let mut reopened = HistoryStore::open(storage, true);
        assert_eq!(reopened.entries(), ["after"]);
    }

    #[test]
    fn a_stale_store_with_an_old_epoch_does_not_write_back() {
        let dir = TempDir::new();
        let storage = HistoryStorage::new(Some(dir.file()));
        let mut bar = HistoryStore::open(storage.clone(), true);
        bar.add("my bank pin is 1234").unwrap();
        storage.forget(); // Settings turned history off, then the bar was never told
        assert!(!dir.file().exists());
        bar.add("fresh").unwrap();
        assert_eq!(on_disk(&dir.file()), Some(vec!["fresh".to_string()]));
        // The raw save path with an old epoch must be a no-op as well.
        let stale = storage.epoch() - 1;
        storage.save_if_current(stale, &["my bank pin is 1234".to_string()]).unwrap();
        assert_eq!(on_disk(&dir.file()), Some(vec!["fresh".to_string()]));
    }

    #[test]
    fn off_then_on_without_a_submit_does_not_resurrect_across_two_instances() {
        let dir = TempDir::new();
        let storage = HistoryStorage::new(Some(dir.file()));
        let mut bar = HistoryStore::open(storage.clone(), true);
        let mut settings = HistoryStore::open(storage.clone(), true);
        bar.add("forget me").unwrap();
        settings.set_persist(false);
        settings.set_persist(true);
        assert!(bar.entries().is_empty());
        assert_eq!(bar.previous(""), None);
        bar.add("hello").unwrap();
        assert_eq!(on_disk(&dir.file()), Some(vec!["hello".to_string()]));
        assert_eq!(HistoryStore::open(storage, true).entries(), ["hello"]);
    }

    #[test]
    fn memory_only_storage_never_touches_disk() {
        let storage = HistoryStorage::new(None);
        let mut store = HistoryStore::open(storage.clone(), true);
        store.add("x").unwrap();
        assert_eq!(store.entries(), ["x"]);
        assert_eq!(storage.read(), None);
    }
}
