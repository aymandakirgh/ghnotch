//! The island window: creation, placement on the chosen display, and the watcher that keeps
//! it right when displays, DPI, work areas or accessibility settings change.
//!
//! Placement maths is `ghn-core`; this file only reads monitors from Tauri and applies the
//! answer. The window is a fixed envelope sized once per display change (ARCHITECTURE 1).

use std::time::Duration;

use ghn_core::display::{target_indices, DisplayDescriptor, ShowOnDisplays};
use ghn_core::placement::{self as pl, LogicalSize, MonitorGeometry, Rect};
use serde::Serialize;
use tauri::window::Color;
use tauri::{
    AppHandle, Emitter, LogicalSize as TauriLogicalSize, Manager, Monitor, WebviewWindow,
    WebviewWindowBuilder,
};
#[cfg(not(windows))]
use tauri::LogicalPosition;
#[cfg(windows)]
use tauri::PhysicalPosition;

use crate::platform;
use crate::AppState;

pub const LABEL: &str = "main";
pub const EVENT_PLACEMENT: &str = "ghn://placement";
pub const EVENT_A11Y: &str = "ghn://a11y";
pub const EVENT_FULLSCREEN: &str = "ghn://fullscreen";

/// One island on the OS primary display. "All displays" needs per-window platform state in
/// `ghn-windows` and `platform/linux.rs` first, so it is not offered yet.
const MODE: ShowOnDisplays = ShowOnDisplays::PrimaryOnly;

/// Where the window goes, computed from the monitor list.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Computed {
    /// Window rect on the virtual desktop, physical pixels.
    pub screen: Rect,
    /// Same position in logical units (what Linux sets).
    pub logical_origin: (i32, i32),
    pub logical: LogicalSize,
    pub scale: f64,
    /// The pill, relative to the window's top left, physical pixels.
    pub pill: Rect,
}

#[derive(Debug, Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
struct Px {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
}

impl From<Rect> for Px {
    fn from(r: Rect) -> Self {
        Px { x: r.x, y: r.y, width: r.w, height: r.h }
    }
}

/// Payload of `ghn://placement`.
#[derive(Debug, Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
struct PlacementEvent {
    window: Px,
    pill: Px,
    scale: f64,
    logical_width: f64,
    logical_height: f64,
}

fn core_rect(m: &Monitor) -> Rect {
    let (p, s) = (m.position(), m.size());
    Rect::new(p.x, p.y, s.width as i32, s.height as i32)
}

fn work_rect(m: &Monitor) -> Rect {
    let w = m.work_area();
    Rect::new(w.position.x, w.position.y, w.size.width as i32, w.size.height as i32)
}

#[cfg(windows)]
fn taskbar_for(monitor: &Rect) -> Option<pl::Taskbar> {
    use ghn_windows::geom::Rect as WinRect;
    use ghn_windows::taskbar::Edge as WinEdge;
    let info = ghn_windows::win::taskbar::query(&WinRect::new(monitor.x, monitor.y, monitor.right(), monitor.bottom()))?;
    let edge = match info.edge {
        WinEdge::Left => pl::Edge::Left,
        WinEdge::Top => pl::Edge::Top,
        WinEdge::Right => pl::Edge::Right,
        WinEdge::Bottom => pl::Edge::Bottom,
    };
    let r = info.rect;
    Some(pl::Taskbar { edge, rect: Rect::new(r.left, r.top, r.width(), r.height()), auto_hide: info.auto_hide })
}

/// Pick the display, run the placement for this OS, and derive the click-through pill.
pub fn compute(app: &AppHandle) -> Option<Computed> {
    let monitors = app.available_monitors().ok()?;
    let primary = app.primary_monitor().ok().flatten();
    let descriptors: Vec<DisplayDescriptor> = monitors
        .iter()
        .map(|m| DisplayDescriptor {
            is_primary: primary.as_ref().is_some_and(|p| p.position() == m.position() && p.size() == m.size()),
            rect: core_rect(m),
        })
        .collect();
    let m = &monitors[*target_indices(&descriptors, MODE).first()?];
    let scale = m.scale_factor();
    let (rect, work) = (core_rect(m), work_rect(m));

    #[cfg(windows)]
    let (screen, logical, logical_origin) = {
        let geo = MonitorGeometry { rect, work_area: None, scale };
        let envelope = pl::envelope_logical(work.h as f64 / scale);
        let placed = pl::place_windows(&geo, taskbar_for(&rect).as_ref(), envelope);
        (placed, envelope, (0, 0))
    };
    #[cfg(not(windows))]
    let (screen, logical, logical_origin) = {
        // Linux callers pass logical geometry with scale 1.0 (placement notes, slice A3).
        let l = |v: i32| (v as f64 / scale).round() as i32;
        let to_logical = |r: Rect| Rect::new(l(r.x), l(r.y), l(r.w), l(r.h));
        let geo = MonitorGeometry { rect: to_logical(rect), work_area: Some(to_logical(work)), scale: 1.0 };
        let envelope = pl::envelope_logical(geo.work_area.map_or(geo.rect.h, |w| w.h) as f64);
        let placed = pl::place_linux(&geo, envelope);
        let p = |v: i32| (v as f64 * scale).round() as i32;
        (Rect::new(p(placed.x), p(placed.y), pl::to_physical(envelope.w, scale), pl::to_physical(envelope.h, scale)), envelope, (placed.x, placed.y))
    };

    let window_px = Rect::new(0, 0, screen.w, screen.h);
    Some(Computed { screen, logical_origin, logical, scale, pill: pl::pill_rect(&window_px, scale) })
}

/// Click-through rect in the coordinates `Platform::set_input_region` expects: screen pixels
/// on Windows (the cursor poll compares screen positions), window-relative elsewhere (GDK).
fn input_rect(c: &Computed) -> platform::Rect {
    let (dx, dy) = if cfg!(windows) { (c.screen.x, c.screen.y) } else { (0, 0) };
    platform::Rect { x: c.pill.x + dx, y: c.pill.y + dy, width: c.pill.w as u32, height: c.pill.h as u32 }
}

/// Move and size the window, tell the platform where the pill is, tell the frontend.
pub fn place(app: &AppHandle) {
    let Some(c) = compute(app) else {
        eprintln!("gh-notch: placement skipped, no monitor to place on");
        return;
    };
    let Some(window) = app.get_webview_window(LABEL) else { return };
    apply(&window, &c);
    let state = app.state::<AppState>();
    state.platform.set_input_region(Some(input_rect(&c)));
    if let Ok(mut last) = state.last_placement.lock() {
        *last = Some(c);
    }
    let _ = app.emit(
        EVENT_PLACEMENT,
        PlacementEvent {
            window: c.screen.into(),
            pill: c.pill.into(),
            scale: c.scale,
            logical_width: c.logical.w,
            logical_height: c.logical.h,
        },
    );
}

fn apply(window: &WebviewWindow, c: &Computed) {
    let size = TauriLogicalSize::new(c.logical.w, c.logical.h);
    // Position first and size second: across monitors with different DPI the size must be set
    // after the DPI change, and the `ScaleFactorChanged` handler runs `place` again.
    #[cfg(windows)]
    {
        let _ = window.set_position(PhysicalPosition::new(c.screen.x, c.screen.y));
        let _ = window.set_size(size);
    }
    #[cfg(not(windows))]
    {
        let _ = window.set_position(LogicalPosition::new(c.logical_origin.0, c.logical_origin.1));
        let _ = window.set_size(size);
    }
}

/// Hidden island window, already placed. The options of ARCHITECTURE 1.1 and 1.2 (transparent,
/// undecorated, topmost, no taskbar, no shadow, not focusable) are in `tauri.conf.json`
/// (`create: false`, so the platform step can run before the window is shown); the three that
/// have no config key are set here. The caller applies `prepare_window` or `start`, then shows.
pub fn create(app: &AppHandle) -> tauri::Result<WebviewWindow> {
    let config = app
        .config()
        .app
        .windows
        .iter()
        .find(|w| w.label == LABEL)
        .ok_or_else(|| tauri::Error::WindowNotFound)?;
    let mut builder = WebviewWindowBuilder::from_config(app, config)?
        // WebKitGTK and WebView2 both need the page background cleared as well.
        .background_color(Color(0, 0, 0, 0))
        // Nothing typed into the command bar may land in a webview profile.
        .incognito(true)
        .general_autofill_enabled(false);
    if let Some(c) = compute(app) {
        builder = builder.inner_size(c.logical.w, c.logical.h);
    }
    let window = builder.build()?;
    place(app);
    Ok(window)
}

/// `--hold`: the pointer must not move the island out of the pinned state.
#[cfg(windows)]
pub fn pin_for_hold(held: bool) {
    if held {
        platform::windows::shared().set_pinned(true);
    }
}

const TICK: Duration = Duration::from_secs(1);
const MONITOR_EVERY: u32 = 2;
const A11Y_EVERY: u32 = 5;

/// Re-place on display, work-area or taskbar changes (Tauri emits no monitor-added event, so
/// the list is re-read every 2 s), and publish full-screen and accessibility changes.
pub fn watch(app: AppHandle) {
    let spawned = std::thread::Builder::new().name("ghn-watch".into()).spawn(move || {
        let mut tick: u32 = 0;
        let mut hidden = false;
        let mut a11y: Option<(bool, bool)> = None;
        loop {
            std::thread::sleep(TICK);
            tick = tick.wrapping_add(1);
            let state = app.state::<AppState>();

            if tick % MONITOR_EVERY == 0 {
                let now = compute(&app);
                let changed = state.last_placement.lock().map(|last| *last != now && now.is_some()).unwrap_or(false);
                if changed {
                    let handle = app.clone();
                    let _ = app.run_on_main_thread(move || place(&handle));
                }
            }

            // Windows hides the island itself and records the verdict; X11 needs us to do it,
            // and layer-shell leaves it to the compositor.
            #[cfg(windows)]
            let fullscreen = platform::windows::shared().hidden();
            #[cfg(not(windows))]
            let fullscreen = state.platform.fullscreen_active();
            if fullscreen != hidden {
                hidden = fullscreen;
                let _ = app.emit(EVENT_FULLSCREEN, fullscreen);
                #[cfg(not(windows))]
                {
                    let handle = app.clone();
                    let _ = app.run_on_main_thread(move || {
                        if let Some(w) = handle.get_webview_window(LABEL) {
                            if fullscreen {
                                eprintln!("gh-notch: a full-screen window is up, hiding the island");
                                let _ = w.hide();
                            } else {
                                let _ = w.show();
                                place(&handle);
                            }
                        }
                    });
                }
            }

            if tick % A11Y_EVERY == 0 || a11y.is_none() {
                let now = (state.platform.reduce_motion(), state.platform.high_contrast());
                if a11y != Some(now) {
                    a11y = Some(now);
                    let _ = app.emit(EVENT_A11Y, serde_json::json!({ "reduceMotion": now.0, "highContrast": now.1 }));
                }
            }
        }
    });
    if spawned.is_err() {
        eprintln!("gh-notch: display watcher did not start");
    }
}
