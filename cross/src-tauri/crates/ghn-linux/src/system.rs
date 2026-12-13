//! Reads the accessibility settings from the running desktop. Every failure is "unknown",
//! so the frontend's `prefers-reduced-motion` stays the fallback.

use crate::settings;
use std::io::Read;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

/// `gsettings get <schema> <key>` with a timeout so a missing session bus cannot hang the caller.
fn gsettings(schema: &str, key: &str) -> Option<String> {
    let mut child = Command::new("gsettings")
        .args(["get", schema, key])
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .ok()?;
    let deadline = Instant::now() + Duration::from_millis(800);
    loop {
        match child.try_wait().ok()? {
            Some(status) if status.success() => {
                let mut out = String::new();
                child.stdout.take()?.read_to_string(&mut out).ok()?;
                return Some(out);
            }
            Some(_) => return None,
            None if Instant::now() >= deadline => {
                let _ = child.kill();
                let _ = child.wait();
                return None;
            }
            None => std::thread::sleep(Duration::from_millis(10)),
        }
    }
}

fn kdeglobals() -> Option<String> {
    let path = settings::kdeglobals_path(
        std::env::var("XDG_CONFIG_HOME").ok().as_deref(),
        std::env::var("HOME").ok().as_deref(),
    )?;
    std::fs::read_to_string(path).ok()
}

pub fn reduce_motion() -> bool {
    let gnome = gsettings("org.gnome.desktop.interface", "enable-animations")
        .and_then(|o| settings::parse_gsettings_bool(&o));
    let kde = kdeglobals().and_then(|t| settings::parse_kde_animation_factor(&t));
    settings::reduce_motion(gnome, kde)
}

pub fn high_contrast() -> bool {
    let flag = gsettings("org.gnome.desktop.a11y.interface", "high-contrast")
        .and_then(|o| settings::parse_gsettings_bool(&o));
    let theme = gsettings("org.gnome.desktop.interface", "gtk-theme")
        .and_then(|o| settings::parse_gsettings_string(&o));
    let scheme = kdeglobals().and_then(|t| settings::parse_kde_color_scheme(&t));
    settings::high_contrast(flag, theme.as_deref(), scheme.as_deref())
}
