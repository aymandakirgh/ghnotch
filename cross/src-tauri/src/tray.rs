//! Tray icon with Settings and Quit: the way back in when the island has no taskbar button and
//! no Alt-Tab entry (ARCHITECTURE 1.1).

use tauri::menu::{MenuBuilder, MenuItem};
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, Manager};

use crate::commands::window::show_settings;

const SETTINGS_ID: &str = "settings";
const QUIT_ID: &str = "quit";

/// libayatana-appindicator is loaded at run time and the tray crate panics when it is absent,
/// which the release profile (`panic = "abort"`) turns into a crash at start. Look first.
#[cfg(target_os = "linux")]
fn tray_library_present() -> bool {
    ["libayatana-appindicator3.so.1", "libappindicator3.so.1"].iter().any(|name| {
        // SAFETY: loading a shared library runs its initialisers; these two are the system's
        // own tray libraries, the same ones tauri would load a moment later.
        unsafe { libloading::Library::new(*name) }.is_ok()
    })
}

#[cfg(not(target_os = "linux"))]
fn tray_library_present() -> bool {
    true
}

pub fn build(app: &AppHandle) {
    if !tray_library_present() {
        eprintln!("gh-notch: no tray library found (libayatana-appindicator3), starting without a tray icon");
        return;
    }
    if let Err(e) = try_build(app) {
        eprintln!("gh-notch: tray icon not created: {e}");
    }
}

fn try_build(app: &AppHandle) -> tauri::Result<()> {
    let settings = MenuItem::with_id(app, SETTINGS_ID, "Settings", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, QUIT_ID, "Quit gh-notch", true, None::<&str>)?;
    let menu = MenuBuilder::new(app).items(&[&settings, &quit]).build()?;
    let mut builder = TrayIconBuilder::with_id("main")
        .tooltip("gh-notch")
        .menu(&menu)
        .on_menu_event(|app, event| match event.id().as_ref() {
            SETTINGS_ID => show_settings(app),
            QUIT_ID => app.exit(0),
            _ => {}
        });
    if let Some(icon) = app.default_window_icon() {
        builder = builder.icon(icon.clone());
    }
    let tray = builder.build(app)?;
    // The handle owns the icon; keep it for as long as the app runs.
    app.manage(tray);
    Ok(())
}
