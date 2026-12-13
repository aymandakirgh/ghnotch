//! Full-screen detection on X11 and XWayland through x11rb (pure Rust, no libxcb).
//! Needs a running X server, so it is only exercised on Linux.

use crate::fullscreen;
use crate::geometry::Rect;
use std::sync::Mutex;
use x11rb::connection::Connection;
use x11rb::protocol::xproto::{AtomEnum, ConnectionExt};
use x11rb::rust_connection::RustConnection;

struct Watcher {
    conn: RustConnection,
    root: u32,
    active_window: u32,
    wm_state: u32,
    fullscreen: u32,
}

static WATCHER: Mutex<Option<Watcher>> = Mutex::new(None);

fn intern(conn: &RustConnection, name: &str) -> Option<u32> {
    Some(conn.intern_atom(false, name.as_bytes()).ok()?.reply().ok()?.atom)
}

fn connect() -> Option<Watcher> {
    let (conn, screen) = RustConnection::connect(None).ok()?;
    let root = conn.setup().roots.get(screen)?.root;
    Some(Watcher {
        active_window: intern(&conn, "_NET_ACTIVE_WINDOW")?,
        wm_state: intern(&conn, "_NET_WM_STATE")?,
        fullscreen: intern(&conn, "_NET_WM_STATE_FULLSCREEN")?,
        conn,
        root,
    })
}

fn query(w: &Watcher) -> Option<(bool, Option<Rect>)> {
    let active = w
        .conn
        .get_property(false, w.root, w.active_window, AtomEnum::WINDOW, 0, 1)
        .ok()?
        .reply()
        .ok()?
        .value32()?
        .next()
        .filter(|id| *id != 0);
    let Some(win) = active else { return Some((false, None)) };
    let state: Vec<u32> = w
        .conn
        .get_property(false, win, w.wm_state, AtomEnum::ATOM, 0, 64)
        .ok()?
        .reply()
        .ok()?
        .value32()
        .map(|it| it.collect())
        .unwrap_or_default();
    let is_fullscreen = fullscreen::state_has_fullscreen(&state, w.fullscreen);
    let rect = if is_fullscreen {
        let g = w.conn.get_geometry(win).ok()?.reply().ok()?;
        let t = w.conn.translate_coordinates(win, w.root, 0, 0).ok()?.reply().ok()?;
        Some(Rect { x: t.dst_x as i32, y: t.dst_y as i32, w: g.width as i32, h: g.height as i32 })
    } else {
        None
    };
    Some((is_fullscreen, rect))
}

/// True when the active window is full-screen (on `monitor`, when given). Reconnects after an
/// X error; any failure reads as "not full-screen" so the island is never hidden by mistake.
pub fn fullscreen_active(monitor: Option<&Rect>) -> bool {
    let Ok(mut guard) = WATCHER.lock() else { return false };
    if guard.is_none() {
        *guard = connect();
    }
    let Some(w) = guard.as_ref() else { return false };
    match query(w) {
        Some((fs, rect)) => fullscreen::island_hidden(fs, rect.as_ref(), monitor),
        None => {
            *guard = None;
            false
        }
    }
}
