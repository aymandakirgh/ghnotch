//! AI bar streaming commands (slice A6).
//!
//! Not wired yet. The wiring slice must:
//!   1. add `pub mod ai;` to `commands/mod.rs`;
//!   2. `.manage(commands::ai::AiState::default())` and `.manage(commands::ai::AiConfig::default())`
//!      in the builder;
//!   3. add `commands::ai::ai_stream` and `commands::ai::ai_cancel` to `generate_handler!`;
//!   4. have the settings and secrets slice (A7) call `AiConfig::set` whenever the endpoint or
//!      the API key changes, and enable ghn-core's `tls-ring` feature (or install another rustls
//!      provider before the first `ai_stream`).
//!
//! The API key lives in `AiConfig` on the Rust side only; the webview never sees it. Nothing in
//! this file logs the prompt, the answer or the key.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use ghn_core::dispatcher::{AiEndpoint, Dispatcher};
use serde::Serialize;
use tauri::async_runtime::JoinHandle;
use tauri::ipc::Channel;
use tauri::State;

/// What the webview receives on the channel. `Done` and `Error` are always the last event of a
/// stream that was not cancelled; a cancelled stream sends nothing more.
#[derive(Clone, Serialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum StreamEvent {
    Delta { text: String },
    Done,
    Error { message: String },
}

/// Current endpoint and API key, filled by the settings and secrets commands.
#[derive(Default)]
pub struct AiConfig {
    inner: Mutex<(AiEndpoint, String)>,
}

impl AiConfig {
    pub fn set(&self, endpoint: AiEndpoint, api_key: String) {
        *self.inner.lock().unwrap_or_else(|e| e.into_inner()) = (endpoint, api_key);
    }

    fn dispatcher(&self) -> Dispatcher {
        let (endpoint, key) = self.inner.lock().unwrap_or_else(|e| e.into_inner()).clone();
        Dispatcher::new(endpoint, key)
    }
}

#[derive(Default)]
pub struct AiState {
    next_id: Mutex<u64>,
    running: Arc<Mutex<HashMap<u64, JoinHandle<()>>>>,
}

#[tauri::command]
pub fn ai_stream(
    prompt: String,
    channel: Channel<StreamEvent>,
    state: State<'_, AiState>,
    config: State<'_, AiConfig>,
) -> u64 {
    let id = {
        let mut next = state.next_id.lock().unwrap_or_else(|e| e.into_inner());
        *next += 1;
        *next
    };
    let dispatcher = config.dispatcher();
    let running = state.running.clone();
    // The lock is held across spawn and insert so a task that ends at once cannot remove its
    // entry before it exists.
    let mut map = state.running.lock().unwrap_or_else(|e| e.into_inner());
    let handle = tauri::async_runtime::spawn(async move {
        let sender = channel.clone();
        let result = dispatcher
            .stream(&prompt, |text| {
                let _ = sender.send(StreamEvent::Delta { text: text.to_owned() });
            })
            .await;
        let _ = channel.send(match result {
            Ok(()) => StreamEvent::Done,
            Err(error) => StreamEvent::Error { message: error.to_string() },
        });
        running.lock().unwrap_or_else(|e| e.into_inner()).remove(&id);
    });
    map.insert(id, handle);
    id
}

/// Aborts the task, which drops the response and closes the connection.
#[tauri::command]
pub fn ai_cancel(stream_id: u64, state: State<'_, AiState>) {
    if let Some(handle) = state.running.lock().unwrap_or_else(|e| e.into_inner()).remove(&stream_id) {
        handle.abort();
    }
}
