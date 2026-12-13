//! Linux implementation, the only file allowed to touch GTK types (slice A4).
//!
//! NOT compiled on the Mac dev host: `glib-sys` needs a Linux pkg-config, so this file is first
//! compiled by the Linux CI job. Everything that can be checked without GTK lives in `ghn-linux`.
//!
//! Wiring the caller must do (neither file is in this slice):
//! 1. `main`: `let strategy = ghn_linux::startup::prepare();` as the first statement.
//! 2. Build the island window with `visible(false)`, then on the main thread
//!    `platform::linux::prepare_window(&window, strategy)` and `window.show()`.
//!    After GTK is up, `ghn_linux::startup::fall_back_to_x11(strategy, usable)` handles a
//!    compositor without layer-shell.
use super::{Platform, Rect};
use ghn_linux::geometry::{self, Rect as CoreRect};
use ghn_linux::input_shape::InputShape;
use ghn_linux::layer_shell::{Config as LayerConfig, LayerShell};
use ghn_linux::session::{self, Strategy};
use gtk::glib::object::ObjectType;
use gtk::prelude::*;
use std::ffi::c_void;
use std::sync::{Arc, Mutex};
use tauri::WebviewWindow;

#[derive(Default)]
struct State {
    strategy: Option<Strategy>,
    windows: Vec<WebviewWindow>,
    layer: Option<Arc<LayerShell>>,
    shape: Option<Arc<InputShape>>,
}

static STATE: Mutex<State> = Mutex::new(State {
    strategy: None,
    windows: Vec::new(),
    layer: None,
    shape: None,
});

/// What `prepare_window` ended up doing.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Prepared {
    /// Plain dock window (X11 or XWayland).
    Dock,
    /// Native layer-shell surface.
    LayerShell,
    /// Layer-shell was wanted but the library or compositor lacks it; the window is a plain
    /// window and the caller should call `ghn_linux::startup::fall_back_to_x11`.
    LayerShellUnavailable,
}

fn lock() -> std::sync::MutexGuard<'static, State> {
    STATE.lock().unwrap_or_else(|e| e.into_inner())
}

fn window_ptr(window: &WebviewWindow) -> Option<*mut c_void> {
    let gtk_window = window.gtk_window().ok()?;
    Some(gtk_window.as_ptr() as *mut c_void)
}

/// Must run on the GTK main thread, before the window is realized (create it hidden, call this,
/// then `show()`). Also registers the window with the `Platform` implementation below.
pub fn prepare_window(window: &WebviewWindow, strategy: Strategy) -> Prepared {
    let mut st = lock();
    st.strategy = Some(strategy);
    st.windows.push(window.clone());
    st.shape = st.shape.take().or_else(|| InputShape::load().map(Arc::new));

    let Ok(gtk_window) = window.gtk_window() else { return Prepared::Dock };
    let raw = gtk_window.as_ptr() as *mut c_void;

    if strategy == Strategy::LayerShell {
        match LayerShell::load() {
            Ok(ls) if ls.is_supported() => {
                let mut cfg = LayerConfig::default();
                if let Some(m) = gdk_monitor_for(window) {
                    cfg.monitor = m;
                }
                if let (Ok(Some(mon)), Ok(pos)) = (window.current_monitor(), window.outer_position()) {
                    let placed = CoreRect::new(pos.x, pos.y, 0, 0);
                    let mon_rect = CoreRect::new(mon.position().x, mon.position().y, mon.size().width as i32, mon.size().height as i32);
                    // The compositor reserves its own panels (exclusive zones).
                    cfg.margins = geometry::margins_from_placement(&mon_rect, &placed, mon.scale_factor(), true);
                }
                // SAFETY: the window is created hidden, so it is not realized yet; main thread.
                unsafe { ls.setup(raw, &cfg) };
                st.layer = Some(Arc::new(ls));
                return Prepared::LayerShell;
            }
            Ok(_) | Err(_) => {
                // Fall through to the dock window so the island still appears.
                set_dock_hints(&gtk_window);
                return Prepared::LayerShellUnavailable;
            }
        }
    }
    set_dock_hints(&gtk_window);
    Prepared::Dock
}

fn set_dock_hints(w: &gtk::ApplicationWindow) {
    w.set_type_hint(gtk::gdk::WindowTypeHint::Dock);
    w.set_keep_above(true);
    w.stick();
    w.set_skip_taskbar_hint(true);
    w.set_skip_pager_hint(true);
    w.set_accept_focus(false);
}

/// `GdkMonitor*` whose logical origin matches the window's Tauri monitor.
fn gdk_monitor_for(window: &WebviewWindow) -> Option<*mut c_void> {
    let mon = window.current_monitor().ok()??;
    let display = gtk::gdk::Display::default()?;
    let monitors: Vec<_> = (0..display.n_monitors()).filter_map(|i| display.monitor(i)).collect();
    let rects: Vec<CoreRect> = monitors
        .iter()
        .map(|m| {
            let g = m.geometry();
            CoreRect::new(g.x(), g.y(), g.width(), g.height())
        })
        .collect();
    let target = CoreRect::new(mon.position().x, mon.position().y, mon.size().width as i32, mon.size().height as i32);
    let idx = geometry::match_monitor(&target, mon.scale_factor(), &rects)?;
    Some(monitors[idx].as_ptr() as *mut c_void)
}

/// Keyboard focus for the command bar (layer-shell only; X11 windows take focus normally).
/// Call with `true` when the bar opens and `false` on collapse.
pub fn set_keyboard(want_keys: bool) {
    let (layer, windows) = {
        let st = lock();
        (st.layer.clone(), st.windows.clone())
    };
    let Some(layer) = layer else { return };
    for w in windows {
        let layer = layer.clone();
        let w2 = w.clone();
        let _ = w.run_on_main_thread(move || {
            if let Some(raw) = window_ptr(&w2) {
                // SAFETY: the pointer is the layer-shell window set up in `prepare_window`.
                unsafe { layer.set_keyboard(raw, want_keys) };
            }
        });
    }
}

/// Input shape as the union of several rects (start and end of an animation).
pub fn set_input_rects(rects: Vec<Rect>) {
    apply_shape(Some(rects));
}

fn apply_shape(rects: Option<Vec<Rect>>) {
    let (shape, windows) = {
        let st = lock();
        (st.shape.clone(), st.windows.clone())
    };
    let Some(shape) = shape else { return };
    for w in windows {
        let scale = w.scale_factor().unwrap_or(1.0);
        let gdk_rects: Option<Vec<CoreRect>> = rects.as_ref().map(|rs| {
            rs.iter()
                .map(|r| geometry::to_gdk_rect(&CoreRect::new(r.x, r.y, r.width as i32, r.height as i32), scale))
                .collect()
        });
        let shape = shape.clone();
        let w2 = w.clone();
        let _ = w.run_on_main_thread(move || {
            if let Some(raw) = window_ptr(&w2) {
                // SAFETY: valid GtkWidget* on the main thread. A false return means the window
                // is not realized yet; the next state change sets it.
                unsafe { shape.set(raw, gdk_rects.as_deref()) };
            }
        });
    }
}

fn monitor_rect(window: &WebviewWindow) -> Option<CoreRect> {
    let m = window.current_monitor().ok()??;
    Some(CoreRect::new(m.position().x, m.position().y, m.size().width as i32, m.size().height as i32))
}

pub struct LinuxPlatform;

impl Platform for LinuxPlatform {
    fn work_area(&self) -> Option<Rect> {
        let w = lock().windows.first()?.clone();
        let m = w.current_monitor().ok()??;
        let a = m.work_area();
        Some(Rect { x: a.position.x, y: a.position.y, width: a.size.width, height: a.size.height })
    }

    fn fullscreen_active(&self) -> bool {
        let (strategy, window) = {
            let st = lock();
            (st.strategy, st.windows.first().cloned())
        };
        // Layer `Overlay`/`Top` handling on native Wayland is the compositor's job, and an
        // X11 client cannot see native Wayland windows anyway.
        if !strategy.is_some_and(session::uses_x11) {
            return false;
        }
        let mon = window.as_ref().and_then(monitor_rect);
        ghn_linux::x11::fullscreen_active(mon.as_ref())
    }

    fn reduce_motion(&self) -> bool {
        ghn_linux::system::reduce_motion()
    }

    fn high_contrast(&self) -> bool {
        ghn_linux::system::high_contrast()
    }

    fn set_input_region(&self, island: Option<Rect>) {
        apply_shape(island.map(|r| vec![r]));
    }
}
