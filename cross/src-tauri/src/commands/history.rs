//! Command history commands (slice A7). NOT compiled yet: whoever wires commands must
//!   1. add `pub mod history;` to `commands/mod.rs`;
//!   2. in `setup`, build the state once and `.manage` it:
//!      `app.manage(commands::history::HistoryState::open(app.path().app_data_dir()?, settings.history_enabled))`
//!      (the settings slice's `commands::settings::SettingsState::load` gives `settings`);
//!   3. register `history_list`, `history_add`, `history_previous`, `history_next`, `history_reset` and
//!      `history_clear` in `generate_handler!`.
//!
//! The webview listens to `history-forgotten` (no payload) and clears its input state and any
//! cursor it holds. The list itself lives only here, in Rust; nothing about history goes to
//! webview storage. Nothing in this file logs a command.

use std::sync::{Mutex, MutexGuard};

use ghn_core::history::{HistoryStorage, HistoryStore};
use tauri::{AppHandle, Emitter, State};

pub const FORGOTTEN_EVENT: &str = "history-forgotten";

/// The one live history the island and Settings share.
pub struct HistoryState {
    store: Mutex<HistoryStore>,
}

impl HistoryState {
    /// `history.json` lives in the app data dir; `persist` is the saved toggle.
    pub fn open(app_data_dir: std::path::PathBuf, persist: bool) -> Self {
        let storage = HistoryStorage::new(Some(app_data_dir.join("history.json")));
        Self { store: Mutex::new(HistoryStore::open(storage, persist)) }
    }

    pub(crate) fn lock(&self) -> MutexGuard<'_, HistoryStore> {
        self.store.lock().unwrap_or_else(|e| e.into_inner())
    }
}

/// Used by the settings commands when the toggle flips.
pub(crate) fn notify_forgotten(app: &AppHandle) {
    let _ = app.emit(FORGOTTEN_EVENT, ());
}

#[tauri::command]
pub fn history_add(command: String, state: State<'_, HistoryState>) -> Result<(), String> {
    state.lock().add(&command).map_err(|e| e.to_string())
}

/// The list as the user should see it now, newest first. The webview keeps a read-only copy so
/// Up and Down stay synchronous; every change still goes through the commands below.
#[tauri::command]
pub fn history_list(state: State<'_, HistoryState>) -> Vec<String> {
    state.lock().entries().to_vec()
}

#[tauri::command]
pub fn history_previous(current_input: String, state: State<'_, HistoryState>) -> Option<String> {
    state.lock().previous(&current_input)
}

#[tauri::command]
pub fn history_next(state: State<'_, HistoryState>) -> Option<String> {
    state.lock().next()
}

#[tauri::command]
pub fn history_reset(state: State<'_, HistoryState>) {
    state.lock().reset_navigation();
}

/// "Clear history": deletes the file, bumps the epoch and tells every webview.
#[tauri::command]
pub fn history_clear(app: AppHandle, state: State<'_, HistoryState>) {
    state.lock().clear();
    notify_forgotten(&app);
}
