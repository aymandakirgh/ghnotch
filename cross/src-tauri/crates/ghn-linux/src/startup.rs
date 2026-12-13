//! Process-level startup actions that must happen before GTK initialises. Linux only.

use crate::layer_shell::LayerShell;
use crate::session::{self, SessionEnv, Strategy};
use std::os::unix::process::CommandExt;
use std::process::Command;

/// First line of `main`: choose the strategy, set `GDK_BACKEND` for GNOME, and re-exec once with
/// `LD_PRELOAD=libgtk-layer-shell.so.0` when native layer-shell is chosen (the library must
/// precede libwayland-client). Returns the strategy for the rest of startup.
///
/// Call before any thread is spawned and before GTK/Tauri start.
pub fn prepare() -> Strategy {
    let env = SessionEnv::from_process_env();
    let strategy = session::decide(&env);
    if let Some(backend) = session::gdk_backend_for(strategy) {
        // SAFETY: single-threaded at the top of main, per the contract above.
        unsafe { std::env::set_var("GDK_BACKEND", backend) };
    }
    // Only re-exec when the library really loads, so a machine without it just takes the
    // fallback instead of printing a loader error on every start.
    if session::needs_preload_reexec(&env, strategy) && LayerShell::load().is_ok() {
        let preload = session::preload_value(env.ld_preload.as_deref());
        reexec(&[(session::ENV_PRELOADED, "1"), ("LD_PRELOAD", &preload)]);
    }
    strategy
}

/// After GTK init: layer-shell was chosen but is unusable. Re-exec once on X11. Returns only
/// when the re-exec is refused (already done once) or fails.
pub fn fall_back_to_x11(strategy: Strategy, layer_shell_usable: bool) {
    let env = SessionEnv::from_process_env();
    if session::should_reexec_x11(&env, strategy, layer_shell_usable) {
        reexec(&[(session::ENV_X11_REEXEC, "1"), ("GDK_BACKEND", "x11")]);
    }
}

fn reexec(vars: &[(&str, &str)]) {
    if let Ok(exe) = std::env::current_exe() {
        let mut cmd = Command::new(exe);
        cmd.args(std::env::args_os().skip(1));
        for (k, v) in vars {
            cmd.env(k, v);
        }
        // `exec` only returns on failure; the process then continues on the fallback.
        let _err = cmd.exec();
    }
}
