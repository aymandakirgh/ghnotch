//! gh-notch for Windows and Linux: app wiring. The decisions live in `ghn-core`, `ghn-windows`
//! and `ghn-linux`; this crate creates the windows, connects them and exposes the commands.

pub mod cli;
pub mod commands;
pub mod island;
pub mod platform;
pub mod tray;

use std::sync::Mutex;
use std::time::Duration;

use tauri::http::{header::{ACCESS_CONTROL_ALLOW_ORIGIN, CONTENT_TYPE}, Response};
use tauri::webview::PageLoadEvent;
use tauri::Manager;

use crate::cli::Cli;
use crate::commands::window::Ready;
use crate::platform::Platform;

/// What `main` learned before GTK started (Linux), nothing elsewhere.
#[cfg(target_os = "linux")]
pub type Strategy = ghn_linux::session::Strategy;
#[cfg(not(target_os = "linux"))]
pub type Strategy = ();

/// Shared state for every command and watcher.
pub struct AppState {
    pub cli: Cli,
    pub platform: Box<dyn Platform>,
    pub ready: Ready,
    /// Last placement applied, so the watcher only re-places on a real change.
    pub last_placement: Mutex<Option<island::Computed>>,
    /// Dropping it stops the Windows cursor poll and full-screen watcher.
    #[cfg(windows)]
    pub island: Mutex<Option<platform::windows::Island>>,
}

impl AppState {
    fn new(cli: Cli) -> Self {
        AppState {
            ready: Ready::new(cli.ready_file.clone()),
            platform: platform::current(),
            cli,
            last_placement: Mutex::new(None),
            #[cfg(windows)]
            island: Mutex::new(None),
        }
    }
}

/// Longest the page may take to call `app_ready` after it loaded before the ready file is
/// written anyway. A frontend that signals makes this irrelevant.
const PAINT_FALLBACK: Duration = Duration::from_secs(3);

/// `ghn-art://<key>` (Windows: `http://ghn-art.localhost/<key>`): cover art bytes from the media
/// watcher, never a remote URL.
fn art_protocol(
    ctx: tauri::UriSchemeContext<'_, tauri::Wry>,
    request: tauri::http::Request<Vec<u8>>,
) -> Response<std::borrow::Cow<'static, [u8]>> {
    let uri = request.uri();
    let path = uri.path().trim_matches('/');
    let key = if path.is_empty() { uri.host().unwrap_or_default() } else { path };
    #[cfg(any(windows, target_os = "linux"))]
    let found = ctx.app_handle().state::<commands::media::MediaState>().art(key);
    #[cfg(not(any(windows, target_os = "linux")))]
    let found: Option<(String, Vec<u8>)> = {
        let _ = (&ctx, key);
        None
    };
    match found {
        Some((content_type, bytes)) => Response::builder()
            .header(CONTENT_TYPE, content_type)
            // The accent colour is read from the pixels with fetch, which is a cross-origin
            // request from the webview; without this header the cover shows but the accent
            // stays white.
            .header(ACCESS_CONTROL_ALLOW_ORIGIN, "*")
            .body(bytes.into())
            .unwrap_or_else(|_| Response::new(Vec::new().into())),
        None => Response::builder().status(404).body(Vec::new().into()).unwrap_or_else(|_| Response::new(Vec::new().into())),
    }
}

pub fn run(strategy: Strategy) {
    let cli = Cli::from_env();
    let mut builder = tauri::Builder::default();
    // A debug run must neither hand over to nor be refused by the user's real instance.
    if !cli.fake_data {
        builder = builder.plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            commands::window::show_settings(app);
        }));
    }

    // The plugin registers nothing with the OS until `settings_set` turns autostart on: Run key on
    // Windows, an XDG autostart entry on Linux. The macOS launcher kind only matters for `pnpm dev`.
    builder
        .plugin(tauri_plugin_autostart::init(tauri_plugin_autostart::MacosLauncher::LaunchAgent, None))
        .manage(AppState::new(cli))
        .manage(commands::media::MediaState::default())
        .manage(commands::ai::AiState::default())
        .manage(commands::ai::AiConfig::default())
        .register_uri_scheme_protocol("ghn-art", |ctx, request| art_protocol(ctx, request))
        .on_page_load(|webview, payload| {
            if webview.label() != island::LABEL || payload.event() != PageLoadEvent::Finished {
                return;
            }
            let app = webview.app_handle().clone();
            std::thread::spawn(move || {
                std::thread::sleep(PAINT_FALLBACK);
                app.state::<AppState>().ready.mark_painted();
            });
        })
        .on_window_event(|window, event| {
            if window.label() == island::LABEL && matches!(event, tauri::WindowEvent::ScaleFactorChanged { .. }) {
                island::place(window.app_handle());
            }
        })
        .invoke_handler(tauri::generate_handler![
            commands::env::env_info,
            commands::battery::battery_snapshot,
            commands::window::app_ready,
            commands::window::island_set_rect,
            commands::window::island_set_state,
            commands::window::open_settings,
            commands::window::quit_app,
            commands::media::media_start,
            commands::media::media_snapshot,
            commands::media::media_play_pause,
            commands::media::media_next,
            commands::media::media_previous,
            commands::media::media_seek,
            commands::ai::ai_stream,
            commands::ai::ai_cancel,
            commands::history::history_list,
            commands::history::history_add,
            commands::history::history_previous,
            commands::history::history_next,
            commands::history::history_reset,
            commands::history::history_clear,
            commands::settings::settings_get,
            commands::settings::settings_presets,
            commands::settings::settings_set,
            commands::settings::secret_set,
            commands::settings::secret_clear,
            commands::settings::secret_status,
        ])
        .setup(move |app| {
            let handle = app.handle().clone();
            manage_user_data(&handle)?;
            let window = island::create(&handle)?;
            show_island(&handle, &window, strategy);
            tray::build(&handle);
            commands::battery::start_poll(handle.clone());
            island::watch(handle);
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("error while running gh-notch");
}

/// Platform step, then show, then place again: the input shape and the Windows rect need a
/// realized window.
fn show_island(app: &tauri::AppHandle, window: &tauri::WebviewWindow, strategy: Strategy) {
    let state = app.state::<AppState>();

    #[cfg(target_os = "linux")]
    {
        use platform::linux::Prepared;
        if platform::linux::prepare_window(window, strategy) == Prepared::LayerShellUnavailable {
            // Returns only when the one re-exec is spent or failed; the plain window then stays.
            ghn_linux::startup::fall_back_to_x11(strategy, false);
        }
        let _ = window.show();
    }
    #[cfg(windows)]
    {
        let _ = strategy;
        island::pin_for_hold(state.cli.hold.is_some());
        match platform::windows::start(window) {
            Some(island) => {
                // Not tao's `show()`: only the raw call is known not to take focus.
                ghn_windows::win::window::show_no_activate(island.hwnd);
                if let Ok(mut slot) = state.island.lock() {
                    *slot = Some(island);
                }
            }
            None => {
                let _ = window.show();
            }
        }
    }
    #[cfg(not(any(target_os = "linux", windows)))]
    {
        let _ = strategy;
        let _ = window.show();
    }

    island::place(app);
    state.ready.mark_shown();
}

/// Settings, history and the API key. A `--fake-data` run keeps them in a throwaway folder with
/// an in-memory key, so a debug run never reads or changes what the user saved.
fn manage_user_data(app: &tauri::AppHandle) -> Result<(), Box<dyn std::error::Error>> {
    use ghn_core::secrets::{InMemoryBackend, SecretStore};

    let (config_dir, data_dir) = if app.state::<AppState>().cli.fake_data {
        let dir = std::env::temp_dir().join(format!("ghn-fake-data-{}", std::process::id()));
        (dir.clone(), dir)
    } else {
        (app.path().app_config_dir()?, app.path().app_data_dir()?)
    };
    let settings = if app.state::<AppState>().cli.fake_data {
        commands::settings::SettingsState::with_secrets(config_dir, SecretStore::new(Box::new(InMemoryBackend::default())))
    } else {
        commands::settings::SettingsState::load(config_dir)
    };
    let history = commands::history::HistoryState::open(data_dir, settings.current().history_enabled);
    commands::settings::sync_ai(&settings, &app.state::<commands::ai::AiConfig>());
    #[cfg(target_os = "linux")]
    app.state::<commands::media::MediaState>().set_remote_art(settings.current().remote_cover_art);
    app.manage(settings);
    app.manage(history);
    Ok(())
}
