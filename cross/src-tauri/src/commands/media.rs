//! Now Playing commands (slice B6). NOT compiled yet: whoever wires commands must
//!   1. add `pub mod media;` to `commands/mod.rs`,
//!   2. `.manage(commands::media::MediaState::default())` on the builder,
//!   3. register `media_start`, `media_snapshot`, `media_play_pause`, `media_next`,
//!      `media_previous`, `media_seek` in `generate_handler!`,
//!   4. serve `ghn-art://<key>` from `MediaState::art(key)` (bytes plus content type).
//!
//! The frontend calls `media_start` once, then listens to `ghn_windows::media::EVENT_NAME`
//! (`ghn-media-changed`, payload `MediaEvent`). Windows only; other targets answer with an
//! error so the frontend can fall back to the Linux source.

use std::sync::Mutex;

#[cfg(windows)]
use std::sync::Arc;

#[cfg(windows)]
use ghn_windows::media::{ArtBlob, MediaEvent, MediaWatcher};
use tauri::{AppHandle, State};

#[cfg(windows)]
use tauri::Emitter;

/// Watcher plus the latest cover art. Local art is always kept (architecture 8.1).
#[derive(Default)]
pub struct MediaState {
    #[cfg(windows)]
    watcher: Mutex<Option<MediaWatcher>>,
    #[cfg(windows)]
    art: Arc<Mutex<Option<(String, Arc<ArtBlob>)>>>,
    #[cfg(not(windows))]
    _unused: Mutex<()>,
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

#[cfg(not(windows))]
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
    #[cfg(not(windows))]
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
    #[cfg(not(windows))]
    {
        let _ = state;
        Err(UNSUPPORTED.to_owned())
    }
}

macro_rules! control {
    ($name:ident, $method:ident) => {
        /// `true` when the player accepted the command.
        #[tauri::command]
        pub async fn $name(state: State<'_, MediaState>) -> Result<bool, String> {
            #[cfg(windows)]
            {
                state.with_watcher(|w| w.$method())
            }
            #[cfg(not(windows))]
            {
                let _ = state;
                Err(UNSUPPORTED.to_owned())
            }
        }
    };
}

control!(media_play_pause, toggle_play_pause);
control!(media_next, next);
control!(media_previous, previous);

/// Absolute position in seconds; clamped to the track, non-finite values are refused.
#[tauri::command]
pub async fn media_seek(state: State<'_, MediaState>, seconds: f64) -> Result<bool, String> {
    #[cfg(windows)]
    {
        state.with_watcher(|w| w.seek(seconds))
    }
    #[cfg(not(windows))]
    {
        let _ = (state, seconds);
        Err(UNSUPPORTED.to_owned())
    }
}
