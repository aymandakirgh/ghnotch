//! Session detection and the choice of window strategy. Pure: inputs are environment values.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SessionType {
    X11,
    Wayland,
    Unknown,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Compositor {
    Gnome,
    Kde,
    Sway,
    Hyprland,
    /// Other compositors known to implement wlr-layer-shell (river, labwc, niri, Mir, COSMIC...).
    Wlroots,
    Other,
}

/// How the island window is built.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Strategy {
    /// Plain Tauri window with GDK type hint Dock.
    X11,
    /// GNOME on Wayland: Mutter has no layer-shell, so run the X11 path through XWayland.
    XWaylandFallback,
    /// Native Wayland through libgtk-layer-shell, loaded at runtime.
    LayerShell,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct SessionEnv {
    pub xdg_session_type: Option<String>,
    pub xdg_current_desktop: Option<String>,
    pub wayland_display: Option<String>,
    pub display: Option<String>,
    pub gdk_backend: Option<String>,
    pub ld_preload: Option<String>,
    /// Set by a previous re-exec so we never loop.
    pub preloaded_flag: bool,
    pub x11_reexec_flag: bool,
}

pub const ENV_PRELOADED: &str = "GHN_LS_PRELOADED";
pub const ENV_X11_REEXEC: &str = "GHN_X11_REEXEC";

impl SessionEnv {
    pub fn from_lookup(get: impl Fn(&str) -> Option<String>) -> Self {
        let non_empty = |k: &str| get(k).filter(|v| !v.is_empty());
        SessionEnv {
            xdg_session_type: non_empty("XDG_SESSION_TYPE"),
            xdg_current_desktop: non_empty("XDG_CURRENT_DESKTOP"),
            wayland_display: non_empty("WAYLAND_DISPLAY"),
            display: non_empty("DISPLAY"),
            gdk_backend: non_empty("GDK_BACKEND"),
            ld_preload: non_empty("LD_PRELOAD"),
            preloaded_flag: non_empty(ENV_PRELOADED).is_some(),
            x11_reexec_flag: non_empty(ENV_X11_REEXEC).is_some(),
        }
    }

    pub fn from_process_env() -> Self {
        Self::from_lookup(|k| std::env::var(k).ok())
    }

    pub fn session_type(&self) -> SessionType {
        match self.xdg_session_type.as_deref().map(str::to_ascii_lowercase).as_deref() {
            Some("wayland") => SessionType::Wayland,
            Some("x11") => SessionType::X11,
            // tty, unspecified or garbage: trust the display variables.
            _ if self.wayland_display.is_some() => SessionType::Wayland,
            _ if self.display.is_some() => SessionType::X11,
            _ => SessionType::Unknown,
        }
    }

    pub fn compositor(&self) -> Compositor {
        let desktops = self.xdg_current_desktop.as_deref().unwrap_or("").to_ascii_lowercase();
        let has = |name: &str| desktops.split(':').any(|d| d == name);
        if has("gnome") || has("ubuntu") && !has("kde") && !has("sway") {
            Compositor::Gnome
        } else if has("kde") {
            Compositor::Kde
        } else if has("sway") {
            Compositor::Sway
        } else if has("hyprland") {
            Compositor::Hyprland
        } else if ["river", "labwc", "niri", "wayfire", "cosmic", "mir", "miracle", "wlroots", "dwl"]
            .iter()
            .any(|n| has(n))
        {
            Compositor::Wlroots
        } else {
            Compositor::Other
        }
    }
}

pub fn decide(env: &SessionEnv) -> Strategy {
    // The user, or our own re-exec, already forced GDK onto X11.
    if env.gdk_backend.as_deref().map(|b| b.split(',').next() == Some("x11")).unwrap_or(false)
        || env.x11_reexec_flag
    {
        return Strategy::X11;
    }
    match env.session_type() {
        SessionType::Wayland => match env.compositor() {
            Compositor::Gnome => Strategy::XWaylandFallback,
            // Unknown Wayland desktops are tried with layer-shell; support is re-checked after
            // GTK init and falls back to X11 once (`should_reexec_x11`).
            _ => Strategy::LayerShell,
        },
        SessionType::X11 | SessionType::Unknown => Strategy::X11,
    }
}

/// Value for `GDK_BACKEND`, to be set before GTK initialises. `None` leaves GDK to choose.
pub fn gdk_backend_for(strategy: Strategy) -> Option<&'static str> {
    match strategy {
        Strategy::XWaylandFallback => Some("x11"),
        Strategy::X11 | Strategy::LayerShell => None,
    }
}

/// gtk-layer-shell must be loaded before libwayland-client, so a runtime-loaded copy only works
/// when it is preloaded. True when we should re-exec once with `LD_PRELOAD` set.
pub fn needs_preload_reexec(env: &SessionEnv, strategy: Strategy) -> bool {
    strategy == Strategy::LayerShell
        && !env.preloaded_flag
        && !env.ld_preload.as_deref().unwrap_or("").contains("gtk-layer-shell")
}

/// New `LD_PRELOAD` value with the layer-shell soname first.
pub fn preload_value(existing: Option<&str>) -> String {
    match existing {
        Some(e) if !e.is_empty() => format!("libgtk-layer-shell.so.0:{e}"),
        _ => "libgtk-layer-shell.so.0".to_string(),
    }
}

/// After GTK init: layer-shell was chosen but the compositor does not support it (or the
/// library is missing). Re-exec once on X11; never twice.
pub fn should_reexec_x11(env: &SessionEnv, strategy: Strategy, layer_shell_usable: bool) -> bool {
    strategy == Strategy::LayerShell && !layer_shell_usable && !env.x11_reexec_flag
}

/// True when the X11 full-screen check applies (a real X server or XWayland is the display).
pub fn uses_x11(strategy: Strategy) -> bool {
    matches!(strategy, Strategy::X11 | Strategy::XWaylandFallback)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn env(session: &str, desktop: &str) -> SessionEnv {
        SessionEnv {
            xdg_session_type: Some(session.into()),
            xdg_current_desktop: Some(desktop.into()),
            wayland_display: (session == "wayland").then(|| "wayland-0".into()),
            display: Some(":0".into()),
            ..Default::default()
        }
    }

    #[test]
    fn x11_sessions_use_the_plain_window() {
        for d in ["GNOME", "KDE", "XFCE", "ubuntu:GNOME"] {
            assert_eq!(decide(&env("x11", d)), Strategy::X11, "{d}");
        }
    }

    #[test]
    fn gnome_wayland_falls_back_to_xwayland() {
        for d in ["GNOME", "ubuntu:GNOME", "Unity:Unity7:ubuntu"] {
            let e = env("wayland", d);
            assert_eq!(e.compositor(), Compositor::Gnome, "{d}");
            assert_eq!(decide(&e), Strategy::XWaylandFallback);
            assert_eq!(gdk_backend_for(decide(&e)), Some("x11"));
        }
    }

    #[test]
    fn layer_shell_compositors() {
        let cases = [
            ("KDE", Compositor::Kde),
            ("sway", Compositor::Sway),
            ("Hyprland", Compositor::Hyprland),
            ("niri", Compositor::Wlroots),
            ("river", Compositor::Wlroots),
            ("weird", Compositor::Other),
        ];
        for (d, c) in cases {
            let e = env("wayland", d);
            assert_eq!(e.compositor(), c, "{d}");
            assert_eq!(decide(&e), Strategy::LayerShell, "{d}");
            assert_eq!(gdk_backend_for(Strategy::LayerShell), None);
        }
    }

    #[test]
    fn session_type_falls_back_to_display_variables() {
        let mut e = SessionEnv { xdg_session_type: Some("tty".into()), wayland_display: Some("wayland-1".into()), ..Default::default() };
        assert_eq!(e.session_type(), SessionType::Wayland);
        e.wayland_display = None;
        e.display = Some(":1".into());
        assert_eq!(e.session_type(), SessionType::X11);
        e.display = None;
        assert_eq!(e.session_type(), SessionType::Unknown);
        assert_eq!(decide(&e), Strategy::X11);
    }

    #[test]
    fn user_forced_x11_backend_wins_on_wayland() {
        let mut e = env("wayland", "sway");
        e.gdk_backend = Some("x11,wayland".into());
        assert_eq!(decide(&e), Strategy::X11);
        e.gdk_backend = Some("wayland".into());
        assert_eq!(decide(&e), Strategy::LayerShell);
    }

    #[test]
    fn preload_reexec_happens_once() {
        let mut e = env("wayland", "KDE");
        assert!(needs_preload_reexec(&e, Strategy::LayerShell));
        assert!(!needs_preload_reexec(&e, Strategy::X11));
        e.preloaded_flag = true;
        assert!(!needs_preload_reexec(&e, Strategy::LayerShell));
        e.preloaded_flag = false;
        e.ld_preload = Some("/usr/lib/libgtk-layer-shell.so.0".into());
        assert!(!needs_preload_reexec(&e, Strategy::LayerShell));
        assert_eq!(preload_value(None), "libgtk-layer-shell.so.0");
        assert_eq!(preload_value(Some("/x.so")), "libgtk-layer-shell.so.0:/x.so");
    }

    #[test]
    fn unsupported_layer_shell_reexecs_to_x11_once() {
        let mut e = env("wayland", "weird");
        assert!(should_reexec_x11(&e, Strategy::LayerShell, false));
        assert!(!should_reexec_x11(&e, Strategy::LayerShell, true));
        e.x11_reexec_flag = true;
        assert!(!should_reexec_x11(&e, Strategy::LayerShell, false));
        assert_eq!(decide(&e), Strategy::X11);
    }

    #[test]
    fn lookup_ignores_empty_values() {
        let e = SessionEnv::from_lookup(|k| match k {
            "XDG_SESSION_TYPE" => Some(String::new()),
            "DISPLAY" => Some(":0".into()),
            _ => None,
        });
        assert_eq!(e.xdg_session_type, None);
        assert_eq!(e.session_type(), SessionType::X11);
    }
}
