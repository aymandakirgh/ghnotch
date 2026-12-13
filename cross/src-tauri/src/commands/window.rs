//! Window commands: ready signal, click-through rect, interaction state, Settings, Quit.

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};

use serde::Deserialize;
use tauri::{AppHandle, Manager, State, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

use crate::AppState;

pub const SETTINGS_LABEL: &str = "settings";

/// `--ready-file`: written once the window is shown and the first frame is painted, so CI
/// waits on a file instead of a sleep. Native code cannot see a paint, so the frontend says it
/// (`app_ready`); the page-load fallback in `lib.rs` covers a frontend that never does.
pub struct Ready {
    path: Option<PathBuf>,
    shown: AtomicBool,
    painted: AtomicBool,
    written: AtomicBool,
}

impl Ready {
    pub fn new(path: Option<PathBuf>) -> Self {
        Ready {
            path,
            shown: AtomicBool::new(false),
            painted: AtomicBool::new(false),
            written: AtomicBool::new(false),
        }
    }

    pub fn mark_shown(&self) {
        self.shown.store(true, Ordering::SeqCst);
        self.try_write();
    }

    pub fn mark_painted(&self) {
        self.painted.store(true, Ordering::SeqCst);
        self.try_write();
    }

    pub fn is_painted(&self) -> bool {
        self.painted.load(Ordering::SeqCst)
    }

    fn try_write(&self) {
        let Some(path) = &self.path else { return };
        if !(self.shown.load(Ordering::SeqCst) && self.painted.load(Ordering::SeqCst)) {
            return;
        }
        if self.written.swap(true, Ordering::SeqCst) {
            return;
        }
        if let Err(e) = write_atomic(path) {
            eprintln!("gh-notch: ready file not written ({})", e.kind());
        }
    }
}

/// Temp file in the same directory, then rename: a reader never sees a half-written file.
fn write_atomic(path: &std::path::Path) -> std::io::Result<()> {
    if let Some(dir) = path.parent().filter(|d| !d.as_os_str().is_empty()) {
        std::fs::create_dir_all(dir)?;
    }
    let mut tmp = path.as_os_str().to_owned();
    tmp.push(".tmp");
    let tmp = PathBuf::from(tmp);
    std::fs::write(&tmp, b"ready\n")?;
    std::fs::rename(&tmp, path)
}

/// The frontend calls this after its first painted frame (two animation frames after mount).
#[tauri::command]
pub fn app_ready(state: State<'_, AppState>) {
    state.ready.mark_painted();
}

/// Island rect in CSS pixels, relative to the webview. Everything else in the window is
/// click-through. Reported again on every state change and when the spring settles.
#[tauri::command]
pub fn island_set_rect(
    window: WebviewWindow,
    state: State<'_, AppState>,
    x: f64,
    y: f64,
    width: f64,
    height: f64,
) -> Result<(), String> {
    if ![x, y, width, height].iter().all(|v| v.is_finite()) || width < 0.0 || height < 0.0 {
        return Err("island rect must be finite and non-negative".to_owned());
    }
    #[cfg(windows)]
    {
        let rect = crate::platform::windows::island_rect_from_css(&window, x, y, width, height)
            .ok_or_else(|| "window position unknown".to_owned())?;
        crate::platform::windows::shared().set_island(Some(rect));
        let _ = &state;
    }
    #[cfg(not(windows))]
    {
        let scale = window.scale_factor().map_err(|e| e.to_string())?;
        let px = |v: f64| (v * scale).round();
        state.platform.set_input_region(Some(crate::platform::Rect {
            x: px(x) as i32,
            y: px(y) as i32,
            width: px(width) as u32,
            height: px(height) as u32,
        }));
    }
    Ok(())
}

#[derive(Debug, Clone, Copy, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IslandInteraction {
    pub expanded: bool,
    /// Typing or streaming: click-away must not collapse the island.
    #[serde(default)]
    pub pinned: bool,
    /// The command bar needs key presses.
    #[serde(default)]
    pub keyboard: bool,
}

#[tauri::command]
pub fn island_set_state(window: WebviewWindow, state: State<'_, AppState>, interaction: IslandInteraction) {
    // `--hold` keeps the island where CI put it, whatever the pointer does.
    let held = state.cli.hold.is_some();
    #[cfg(windows)]
    {
        let shared = crate::platform::windows::shared();
        shared.set_expanded(interaction.expanded);
        shared.set_pinned(interaction.pinned || held);
        let _ = (&window, &state);
    }
    #[cfg(not(windows))]
    {
        // Windows toggles focus from its cursor poll; elsewhere the command bar asks for it.
        let _ = (held, interaction.expanded, interaction.pinned);
        let _ = window.set_focusable(interaction.keyboard);
        if interaction.keyboard {
            let _ = window.set_focus();
        }
        #[cfg(target_os = "linux")]
        crate::platform::linux::set_keyboard(interaction.keyboard);
    }
}

/// Opens Settings, or brings the open one forward.
pub fn show_settings(app: &AppHandle) {
    if let Some(w) = app.get_webview_window(SETTINGS_LABEL) {
        let _ = w.show();
        let _ = w.set_focus();
        return;
    }
    let built = WebviewWindowBuilder::new(app, SETTINGS_LABEL, WebviewUrl::App("settings.html".into()))
        .title("gh-notch Settings")
        .inner_size(560.0, 640.0)
        .min_inner_size(420.0, 360.0)
        .incognito(true)
        .general_autofill_enabled(false)
        .build();
    if let Err(e) = built {
        eprintln!("gh-notch: Settings window did not open: {e}");
    }
}

#[tauri::command]
pub fn open_settings(app: AppHandle) {
    show_settings(&app);
}

#[tauri::command]
pub fn quit_app(app: AppHandle) {
    app.exit(0);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_path(name: &str) -> PathBuf {
        std::env::temp_dir().join(format!("ghn-ready-test-{}-{name}", std::process::id()))
    }

    #[test]
    fn ready_file_needs_both_shown_and_painted() {
        let path = temp_path("both");
        let _ = std::fs::remove_file(&path);
        let ready = Ready::new(Some(path.clone()));
        ready.mark_shown();
        assert!(!path.exists(), "shown alone must not write");
        ready.mark_painted();
        assert!(path.exists());
        assert!(!path.with_extension("tmp").exists());
        std::fs::remove_file(&path).unwrap();
    }

    #[test]
    fn ready_file_is_written_once_and_in_any_order() {
        let path = temp_path("once");
        let _ = std::fs::remove_file(&path);
        let ready = Ready::new(Some(path.clone()));
        ready.mark_painted();
        assert!(!path.exists(), "painted alone must not write");
        ready.mark_shown();
        assert!(path.exists());
        std::fs::remove_file(&path).unwrap();
        ready.mark_painted();
        assert!(!path.exists(), "a second signal must not rewrite it");
    }

    #[test]
    fn no_path_means_no_file_and_no_panic() {
        let ready = Ready::new(None);
        ready.mark_shown();
        ready.mark_painted();
        assert!(ready.is_painted());
    }

    #[test]
    fn missing_parent_directory_is_created() {
        let dir = temp_path("dir");
        let path = dir.join("nested").join("ready");
        let ready = Ready::new(Some(path.clone()));
        ready.mark_shown();
        ready.mark_painted();
        assert!(path.exists());
        std::fs::remove_dir_all(dir).unwrap();
    }
}
