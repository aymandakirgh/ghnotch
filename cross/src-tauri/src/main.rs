#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    // Linux: pick the display strategy and set GDK_BACKEND before GTK or any thread exists.
    #[cfg(target_os = "linux")]
    let strategy = ghn_linux::startup::prepare();
    #[cfg(not(target_os = "linux"))]
    let strategy = ();
    gh_notch_cross_lib::run(strategy);
}
