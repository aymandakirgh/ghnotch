//! Now Playing commands (slice B6). NOT compiled yet: whoever wires commands must
//!   1. add `pub mod media;` to `commands/mod.rs`,
//!   2. `.manage(commands::media::MediaState::default())` on the builder,
//!   3. register `media_start`, `media_snapshot`, `media_play_pause`, `media_next`,
//!      `media_previous`, `media_seek` in `generate_handler!`,
//!   4. serve `ghn-art://<key>` from `MediaState::art(key)` (bytes plus content type).
//!
//! The frontend calls `media_start` once, then listens to `ghn_windows::media::EVENT_NAME`
//! (`ghn-media-changed`, payload `MediaEvent`). Windows and Linux; other targets answer with an
//! error on other targets. Linux (slice A8) reads MPRIS with the same event name and payload,
//! see `media/linux.rs`; the page must serve `ghn-art://` from `MediaState::art` there too.

use std::sync::Mutex;

#[cfg(windows)]
use std::sync::Arc;

#[cfg(windows)]
use ghn_windows::media::{ArtBlob, MediaEvent, MediaWatcher};
use tauri::{AppHandle, State};

#[cfg(any(windows, target_os = "linux"))]
use tauri::Emitter;

#[cfg(target_os = "linux")]
mod linux;
#[cfg(target_os = "linux")]
use ghn_linux::mpris::{ControlKind, MprisHandle};

/// Watcher plus the latest cover art. Local art is always kept (architecture 8.1).
#[derive(Default)]
pub struct MediaState {
    #[cfg(windows)]
    watcher: Mutex<Option<MediaWatcher>>,
    #[cfg(windows)]
    art: Arc<Mutex<Option<(String, Arc<ArtBlob>)>>>,
    /// MPRIS worker, started by `media_start`. An `Arc` so a command can await it without
    /// holding the lock.
    #[cfg(target_os = "linux")]
    mpris: Mutex<Option<std::sync::Arc<MprisHandle>>>,
    #[cfg(target_os = "linux")]
    shared: std::sync::Arc<linux::Shared>,
    #[cfg(not(any(windows, target_os = "linux")))]
    _unused: Mutex<()>,
}

#[cfg(target_os = "linux")]
impl MediaState {
    /// Bytes and content type for an `art_key` from a recent event, for the URI scheme.
    pub fn art(&self, key: &str) -> Option<(String, Vec<u8>)> {
        self.shared.art(key)
    }

    /// The Settings toggle for remote cover art changed.
    pub fn set_remote_art(&self, on: bool) {
        if let Ok(g) = self.mpris.lock() {
            if let Some(h) = g.as_ref() {
                h.set_remote_art(on);
            }
        }
    }

    fn handle(&self) -> Result<std::sync::Arc<MprisHandle>, String> {
        let g = self.mpris.lock().map_err(|_| "media state poisoned".to_owned())?;
        g.clone().ok_or_else(|| "media_start has not run".to_owned())
    }

    /// Run a control on the session the island shows, and keep showing it for a while.
    async fn control_target<T>(
        &self,
        run: impl FnOnce(std::sync::Arc<MprisHandle>, String) -> std::pin::Pin<Box<dyn std::future::Future<Output = Result<T, String>> + Send>>,
    ) -> Result<T, String> {
        let handle = self.handle()?;
        let target = self.shared.target().ok_or_else(|| "no media session".to_owned())?;
        self.shared.touch(&target);
        run(handle, target).await
    }
}

#[cfg(windows)]
impl MediaState {
    /// Bytes and content type for an `art_key` from the last event, for the URI scheme.
    pub fn art(&self, key: &str) -> Option<(String, Vec<u8>)> {
        let guard = self.art.lock().ok()?;
        let (k, blob) = guard.as_ref()?;
        (k == key).then(|| (blob.content_type.clone(), blob.bytes.clone()))
    }

    fn with_watcher<T>(&self, f: impl FnOnce(&MediaWatcher) -> Result<T, String>) -> Result<T, String> {
        let guard = self.watcher.lock().map_err(|_| "media state poisoned".to_owned())?;
        f(guard.as_ref().ok_or_else(|| "media_start has not run".to_owned())?)
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
const UNSUPPORTED: &str = "Windows media is not available on this platform";

/// Start watching (idempotent) and emit the first state.
#[tauri::command]
pub async fn media_start(app: AppHandle, state: State<'_, MediaState>) -> Result<(), String> {
    #[cfg(windows)]
    {
        let mut slot = state.watcher.lock().map_err(|_| "media state poisoned".to_owned())?;
        if slot.is_some() {
            return Ok(());
        }
        let art = state.art.clone();
        *slot = Some(MediaWatcher::start(move |update| {
            if let Ok(mut a) = art.lock() {
                *a = update
                    .art
                    .zip(update.event.state.as_ref().and_then(|s| s.art_key.clone()))
                    .map(|(blob, key)| (key, blob));
            }
            let _ = app.emit(ghn_windows::media::EVENT_NAME, &update.event);
        })?);
        Ok(())
    }
    #[cfg(target_os = "linux")]
    {
        use tauri::Manager;
        let mut slot = state.mpris.lock().map_err(|_| "media state poisoned".to_owned())?;
        if slot.is_some() {
            return Ok(());
        }
        // Remote cover art is off unless the saved settings say otherwise (ARCHITECTURE 8.1).
        let remote_art = app
            .path()
            .app_config_dir()
            .map(|d| ghn_core::settings::Settings::load(&d.join("settings.json")).remote_cover_art)
            .unwrap_or(false);
        let shared = state.shared.clone();
        *slot = Some(std::sync::Arc::new(MprisHandle::start(remote_art, move |update| {
            let event = shared.apply(update);
            let _ = app.emit(ghn_linux::mpris::EVENT_NAME, &event);
        })?));
        Ok(())
    }
    #[cfg(not(any(windows, target_os = "linux")))]
    {
        let _ = (app, state);
        Err(UNSUPPORTED.to_owned())
    }
}

/// Current state without waiting for an event.
#[tauri::command]
pub async fn media_snapshot(state: State<'_, MediaState>) -> Result<Option<serde_json::Value>, String> {
    #[cfg(windows)]
    {
        let read = state.with_watcher(|w| w.snapshot())?;
        read.map(|(snapshot, _)| {
            let event = MediaEvent {
                reason: ghn_windows::media::ChangeReason::Initial,
                state: Some(snapshot),
            };
            serde_json::to_value(event).map_err(|e| e.to_string())
        })
        .transpose()
    }
    #[cfg(target_os = "linux")]
    {
        let sessions = state.handle()?.snapshot().await?;
        let event = state.shared.snapshot_event(sessions);
        event.state.is_some().then(|| serde_json::to_value(event).map_err(|e| e.to_string())).transpose()
    }
    #[cfg(not(any(windows, target_os = "linux")))]
    {
        let _ = state;
        Err(UNSUPPORTED.to_owned())
    }
}

macro_rules! control {
    ($name:ident, $method:ident, $kind:ident) => {
        /// `true` when the player accepted the command.
        #[tauri::command]
        pub async fn $name(state: State<'_, MediaState>) -> Result<bool, String> {
            #[cfg(windows)]
            {
                state.with_watcher(|w| w.$method())
            }
            #[cfg(target_os = "linux")]
            {
                state
                    .control_target(|h, name| Box::pin(async move { h.control(&name, ControlKind::$kind).await }))
                    .await
            }
            #[cfg(not(any(windows, target_os = "linux")))]
            {
                let _ = state;
                Err(UNSUPPORTED.to_owned())
            }
        }
    };
}

control!(media_play_pause, toggle_play_pause, PlayPause);
control!(media_next, next, Next);
control!(media_previous, previous, Previous);

/// Absolute position in seconds; clamped to the track, non-finite values are refused.
#[tauri::command]
pub async fn media_seek(state: State<'_, MediaState>, seconds: f64) -> Result<bool, String> {
    #[cfg(windows)]
    {
        state.with_watcher(|w| w.seek(seconds))
    }
    #[cfg(target_os = "linux")]
    {
        state.control_target(|h, name| Box::pin(async move { h.seek(&name, seconds).await })).await
    }
    #[cfg(not(any(windows, target_os = "linux")))]
    {
        let _ = (state, seconds);
        Err(UNSUPPORTED.to_owned())
    }
}
