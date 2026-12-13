//! Settings and API key commands (slice A7). NOT compiled yet: whoever wires commands must
//!   1. add `pub mod settings;` to `commands/mod.rs` (after `history` and `ai`, which it uses);
//!   2. in `setup`, `.manage(commands::settings::SettingsState::load(app.path().app_config_dir()?))`,
//!      then the history state from `settings.history_enabled` (see `commands/history.rs`), then
//!      call `commands::settings::sync_ai(&settings_state, &ai_config)` once so the dispatcher
//!      has the saved endpoint and key at startup;
//!   3. register `settings_get`, `settings_presets`, `settings_set`, `secret_set`, `secret_clear`
//!      and `secret_status` in `generate_handler!`.
//! Autostart and the display choice are stored here; `settings_set` applies autostart through
//! tauri-plugin-autostart (slice A9).
//!
//! The API key goes webview to Rust through `secret_set` and never back: `secret_status` says
//! whether one is set and whether it will survive a restart. Nothing here logs the key.

use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};

use ghn_core::secrets::{SecretStatus, SecretStore};
use ghn_core::settings::{presets, Preset, Settings};
use tauri::{AppHandle, Manager, State};
use tauri_plugin_autostart::ManagerExt;

use crate::AppState;

use super::ai::AiConfig;
use super::history::{notify_forgotten, HistoryState};

pub struct SettingsState {
    path: PathBuf,
    settings: Mutex<Settings>,
    secrets: SecretStore,
}

impl SettingsState {
    /// Reads `settings.json` from the app config dir (defaults when absent) and uses the OS
    /// credential store, or memory when there is none.
    pub fn load(app_config_dir: PathBuf) -> Self {
        Self::with_secrets(app_config_dir, SecretStore::system())
    }

    pub fn with_secrets(app_config_dir: PathBuf, secrets: SecretStore) -> Self {
        let path = app_config_dir.join("settings.json");
        let settings = Mutex::new(Settings::load(&path));
        Self { path, settings, secrets }
    }

    pub fn current(&self) -> Settings {
        self.lock().clone()
    }

    fn lock(&self) -> MutexGuard<'_, Settings> {
        self.settings.lock().unwrap_or_else(|e| e.into_inner())
    }
}

/// Pushes the saved endpoint and key to the dispatcher's config.
pub fn sync_ai(state: &SettingsState, ai: &AiConfig) {
    ai.set(state.current().endpoint, state.secrets.api_key().unwrap_or_default());
}

/// What the OS says about the startup entry, or the saved choice when it cannot be read. A
/// `--fake-data` run never touches the OS.
fn os_autostart(app: &AppHandle, saved: bool) -> bool {
    if app.state::<AppState>().cli.fake_data {
        return saved;
    }
    app.autolaunch().is_enabled().unwrap_or(saved)
}

/// Puts the OS entry in line with `want`. True when it now matches (or nothing needed doing).
fn apply_autostart(app: &AppHandle, want: bool) -> bool {
    if app.state::<AppState>().cli.fake_data {
        return true;
    }
    let launch = app.autolaunch();
    if launch.is_enabled().unwrap_or(!want) == want {
        return true;
    }
    let done = if want { launch.enable() } else { launch.disable() };
    if let Err(e) = &done {
        eprintln!("gh-notch: startup entry not changed: {e}");
    }
    done.is_ok()
}

/// The saved settings. `autostart` is what the OS has now, so a startup entry removed in Task
/// Manager or by hand shows as off.
#[tauri::command]
pub fn settings_get(app: AppHandle, state: State<'_, SettingsState>) -> Settings {
    let mut settings = state.current();
    settings.autostart = os_autostart(&app, settings.autostart);
    settings
}

#[tauri::command]
pub fn settings_presets() -> Vec<Preset> {
    presets()
}

/// Saves everything except the key. Flipping the history toggle forgets the history for every
/// live store, in both directions, before the new value is written.
#[tauri::command]
pub fn settings_set(
    settings: Settings,
    app: AppHandle,
    state: State<'_, SettingsState>,
    history: State<'_, HistoryState>,
    ai: State<'_, AiConfig>,
) -> Result<Settings, String> {
    let mut next = settings;
    next.endpoint.base_url = next.endpoint.base_url.trim().to_string();
    next.endpoint.model = next.endpoint.model.trim().to_string();
    // A startup entry the OS refused is saved as off, and the returned value says so.
    if !apply_autostart(&app, next.autostart) {
        next.autostart = os_autostart(&app, false);
    }

    let history_changed = {
        let mut store = history.lock();
        let changed = store.persist() != next.history_enabled;
        store.set_persist(next.history_enabled);
        changed
    };
    if history_changed {
        notify_forgotten(&app);
    }

    next.save(&state.path).map_err(|e| e.to_string())?;
    *state.lock() = next.clone();
    #[cfg(target_os = "linux")]
    {
        app.state::<super::media::MediaState>().set_remote_art(next.remote_cover_art);
    }
    sync_ai(&state, &ai);
    Ok(next)
}

#[tauri::command]
pub fn secret_set(key: String, state: State<'_, SettingsState>, ai: State<'_, AiConfig>) -> SecretStatus {
    let status = state.secrets.set_api_key(key.trim());
    sync_ai(&state, &ai);
    status
}

#[tauri::command]
pub fn secret_clear(state: State<'_, SettingsState>, ai: State<'_, AiConfig>) -> SecretStatus {
    let status = state.secrets.clear_api_key();
    sync_ai(&state, &ai);
    status
}

#[tauri::command]
pub fn secret_status(state: State<'_, SettingsState>) -> SecretStatus {
    state.secrets.status()
}
