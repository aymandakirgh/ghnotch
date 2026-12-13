//! Windows implementation (slice B3). Decisions live in `ghn-windows`; this file binds them
//! to the Tauri window: reads for the `Platform` trait, and `start`, which applies the island
//! styles and runs the three watcher threads (cursor poll, full-screen watcher, foreground
//! hook).
//!
//! Nothing here has run on Windows yet; it is compile-checked only (see B3 notes).
// The app wiring (slice A5) calls these; until then nothing in the crate does.
#![allow(dead_code)]

use std::sync::atomic::{AtomicBool, AtomicIsize, Ordering};
use std::sync::{Arc, OnceLock};
use std::thread;

use ghn_windows::fullscreen::{self, FullscreenProbe};
use ghn_windows::geom::{Point, Rect as WinRect};
use ghn_windows::poll::{self, IslandShared, PollSink};
use ghn_windows::win::{a11y, cursor::OsCursor, dpi, dwm, monitor, window};
use ghn_windows::Hwnd;
use tauri::{Emitter, WebviewWindow};

use super::{Platform, Rect};

/// Frontend event raised when the poll sees a click outside an expanded, unpinned island.
pub const COLLAPSE_EVENT: &str = "ghn://collapse";

static ISLAND_HWND: AtomicIsize = AtomicIsize::new(0);
static SHARED: OnceLock<Arc<IslandShared>> = OnceLock::new();

/// State the frontend commands write (island rect, expanded, pinned) and the threads read.
pub fn shared() -> Arc<IslandShared> {
    SHARED.get_or_init(|| Arc::new(IslandShared::default())).clone()
}

fn island_hwnd() -> Hwnd {
    ISLAND_HWND.load(Ordering::Relaxed)
}

fn to_win(r: Rect) -> WinRect {
    WinRect::new(r.x, r.y, r.x + r.width as i32, r.y + r.height as i32)
}

fn from_win(r: WinRect) -> Rect {
    Rect { x: r.left, y: r.top, width: r.width().max(0) as u32, height: r.height().max(0) as u32 }
}

pub struct WindowsPlatform;

impl Platform for WindowsPlatform {
    fn work_area(&self) -> Option<Rect> {
        let h = island_hwnd();
        let m = if h != 0 { monitor::of_window(h) } else { None }.or_else(monitor::primary)?;
        Some(from_win(m.work))
    }

    fn fullscreen_active(&self) -> bool {
        fullscreen_probe().is_fullscreen()
    }

    fn reduce_motion(&self) -> bool {
        a11y::reduce_motion_now()
    }

    fn high_contrast(&self) -> bool {
        a11y::high_contrast_now()
    }

    /// `island` is in screen physical pixels. `None` makes the whole window click-through.
    fn set_input_region(&self, island: Option<Rect>) {
        shared().set_island(island.map(to_win));
    }
}

fn fullscreen_probe() -> ghn_windows::win::fullscreen::OsProbe {
    ghn_windows::win::fullscreen::OsProbe { island: island_hwnd() }
}

struct TauriSink {
    window: WebviewWindow,
    hwnd: Hwnd,
}

impl PollSink for TauriSink {
    fn set_ignore_cursor_events(&mut self, ignore: bool) {
        let _ = self.window.set_ignore_cursor_events(ignore);
    }

    fn set_focusable(&mut self, focusable: bool) {
        // Raw style first so activation is allowed by the time Tauri asks for focus.
        window::set_focusable(self.hwnd, focusable);
        let _ = self.window.set_focusable(focusable);
        if focusable {
            let _ = self.window.set_focus();
        }
    }

    fn collapse(&mut self) {
        let _ = self.window.emit(COLLAPSE_EVENT, ());
    }
}

/// Running threads; dropping it stops the poll and the watcher (the hook thread ends with
/// the process).
pub struct Island {
    stop: Arc<AtomicBool>,
    pub hwnd: Hwnd,
}

impl Drop for Island {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
    }
}

/// Apply the island's window behaviour and start the threads. Call once after the window is
/// created (hidden or shown). Returns `None` if the window has no HWND yet.
pub fn start(win: &WebviewWindow) -> Option<Island> {
    let hwnd = win.hwnd().ok()?.0 as Hwnd;
    ISLAND_HWND.store(hwnd, Ordering::Relaxed);

    dpi::ensure_per_monitor_v2();
    window::apply_island_styles(hwnd);
    dwm::apply_square_corners(hwnd);
    // Click-through until the poll sees the cursor on the island.
    let _ = win.set_ignore_cursor_events(true);

    let stop = Arc::new(AtomicBool::new(false));
    let shared = shared();

    {
        let (stop, shared) = (stop.clone(), shared.clone());
        let sink = TauriSink { window: win.clone(), hwnd };
        thread::Builder::new()
            .name("ghn-cursor-poll".into())
            .spawn(move || poll::run(OsCursor, sink, &shared, &stop))
            .ok()?;
    }
    {
        let (stop, shared) = (stop.clone(), shared.clone());
        thread::Builder::new()
            .name("ghn-fullscreen".into())
            .spawn(move || {
                fullscreen::run(
                    fullscreen_probe(),
                    ghn_windows::win::fullscreen::OsVisibility { island: hwnd },
                    &shared,
                    &ghn_windows::win::fullscreen::FOREGROUND_CHANGED,
                    &stop,
                )
            })
            .ok()?;
    }
    thread::Builder::new()
        .name("ghn-foreground-hook".into())
        .spawn(ghn_windows::win::fullscreen::pump_foreground_hook)
        .ok()?;

    Some(Island { stop, hwnd })
}

/// Screen-space island rect from the frontend's CSS-pixel rect, using the window's current
/// origin and DPI scale.
pub fn island_rect_from_css(win: &WebviewWindow, x: f64, y: f64, w: f64, h: f64) -> Option<WinRect> {
    let pos = win.outer_position().ok()?;
    let scale = dpi::scale_of_window(island_hwnd());
    Some(WinRect::from_css(Point { x: pos.x, y: pos.y }, x, y, w, h, scale))
}
