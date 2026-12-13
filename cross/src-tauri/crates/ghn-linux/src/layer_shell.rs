//! libgtk-layer-shell through `libloading`. The gtk-layer-shell crate cannot link next to
//! Tauri 2.13 (`links = "gtk-3"`), and the C library is LGPL, so it is loaded at runtime only.
//! Windows are passed as raw `GtkWindow*` so this crate needs no GTK types.

use crate::geometry::Margins;
use libloading::Library;
use std::ffi::{c_char, c_int, c_uint, c_void, CString};

const LIB_NAMES: [&str; 2] = ["libgtk-layer-shell.so.0", "libgtk-layer-shell.so"];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(C)]
pub enum Layer {
    Background = 0,
    Bottom = 1,
    Top = 2,
    Overlay = 3,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(C)]
pub enum Edge {
    Left = 0,
    Right = 1,
    Top = 2,
    Bottom = 3,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(C)]
pub enum KeyboardMode {
    None = 0,
    Exclusive = 1,
    OnDemand = 2,
}

/// Keyboard mode for "the command bar wants keys". `ON_DEMAND` needs protocol >= 4; older
/// compositors get `EXCLUSIVE`. Not wanting keys is always `None`.
pub fn keyboard_mode(protocol_version: Option<u32>, want_keys: bool) -> KeyboardMode {
    match (want_keys, protocol_version) {
        (false, _) => KeyboardMode::None,
        (true, Some(v)) if v >= 4 => KeyboardMode::OnDemand,
        (true, _) => KeyboardMode::Exclusive,
    }
}

#[derive(Debug, Clone)]
pub struct Config {
    pub layer: Layer,
    pub margins: Margins,
    pub namespace: String,
    /// `GdkMonitor*` of the chosen output, or null for the compositor's choice.
    pub monitor: *mut c_void,
}

impl Default for Config {
    fn default() -> Self {
        // Top, not Overlay: a full-screen window then covers the island with no detection code.
        Config { layer: Layer::Top, margins: Margins::default(), namespace: "gh-notch".into(), monitor: std::ptr::null_mut() }
    }
}

#[derive(Debug)]
pub enum LoadError {
    /// The shared library is not installed.
    Missing(String),
    /// Installed but too old: this symbol does not exist.
    Symbol(&'static str),
}

impl std::fmt::Display for LoadError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            LoadError::Missing(e) => write!(f, "libgtk-layer-shell not available: {e}"),
            LoadError::Symbol(s) => write!(f, "libgtk-layer-shell lacks {s}"),
        }
    }
}

type WinFn = unsafe extern "C" fn(*mut c_void);
type WinIntFn = unsafe extern "C" fn(*mut c_void, c_int);
type WinEdgeBoolFn = unsafe extern "C" fn(*mut c_void, c_int, c_int);
type WinPtrFn = unsafe extern "C" fn(*mut c_void, *mut c_void);
type WinStrFn = unsafe extern "C" fn(*mut c_void, *const c_char);
type SupportedFn = unsafe extern "C" fn() -> c_int;
type VersionFn = unsafe extern "C" fn() -> c_uint;

pub struct LayerShell {
    // Keeps the mapping alive for as long as the copied function pointers below.
    _lib: Library,
    is_supported: SupportedFn,
    init: WinFn,
    set_layer: WinIntFn,
    set_anchor: WinEdgeBoolFn,
    set_margin: WinEdgeBoolFn,
    set_exclusive_zone: WinIntFn,
    set_monitor: WinPtrFn,
    set_namespace: WinStrFn,
    set_keyboard_mode: Option<WinIntFn>,
    set_keyboard_interactivity: Option<WinIntFn>,
    protocol_version: Option<VersionFn>,
}

// The wrapped function pointers are plain C functions; GTK calls must still happen on the main
// thread, which is the caller's contract.
unsafe impl Send for LayerShell {}
unsafe impl Sync for LayerShell {}

macro_rules! sym {
    ($lib:expr, $name:literal, $ty:ty) => {
        unsafe { $lib.get::<$ty>(concat!($name, "\0").as_bytes()) }.map(|s| *s).ok()
    };
}

macro_rules! need {
    ($lib:expr, $name:literal, $ty:ty) => {
        sym!($lib, $name, $ty).ok_or(LoadError::Symbol($name))?
    };
}

impl LayerShell {
    /// Loads the system library. `Err` is the clean fallback path: the caller keeps the plain
    /// window (X11 strategy) and nothing else changes.
    pub fn load() -> Result<LayerShell, LoadError> {
        let mut last = String::new();
        let lib = LIB_NAMES
            .iter()
            .find_map(|n| match unsafe { Library::new(*n) } {
                Ok(l) => Some(l),
                Err(e) => {
                    last = e.to_string();
                    None
                }
            })
            .ok_or(LoadError::Missing(last))?;
        Ok(LayerShell {
            is_supported: need!(lib, "gtk_layer_is_supported", SupportedFn),
            init: need!(lib, "gtk_layer_init_for_window", WinFn),
            set_layer: need!(lib, "gtk_layer_set_layer", WinIntFn),
            set_anchor: need!(lib, "gtk_layer_set_anchor", WinEdgeBoolFn),
            set_margin: need!(lib, "gtk_layer_set_margin", WinEdgeBoolFn),
            set_exclusive_zone: need!(lib, "gtk_layer_set_exclusive_zone", WinIntFn),
            set_monitor: need!(lib, "gtk_layer_set_monitor", WinPtrFn),
            set_namespace: need!(lib, "gtk_layer_set_namespace", WinStrFn),
            set_keyboard_mode: sym!(lib, "gtk_layer_set_keyboard_mode", WinIntFn),
            set_keyboard_interactivity: sym!(lib, "gtk_layer_set_keyboard_interactivity", WinIntFn),
            protocol_version: sym!(lib, "gtk_layer_get_protocol_version", VersionFn),
            _lib: lib,
        })
    }

    /// True when the running compositor implements wlr-layer-shell. Only meaningful after GTK
    /// opened its display.
    pub fn is_supported(&self) -> bool {
        unsafe { (self.is_supported)() != 0 }
    }

    pub fn protocol_version(&self) -> Option<u32> {
        self.protocol_version.map(|f| unsafe { f() })
    }

    /// Make `window` (`GtkWindow*`) a layer surface and apply the island's settings: anchor top
    /// only (centred horizontally), exclusive zone 0 so it never pushes other windows, no
    /// keyboard. Must run before the window is realized: build it with `visible(false)`, call
    /// this, then show it.
    ///
    /// # Safety
    /// `window` must be a valid, not yet realized `GtkWindow*`, used on the GTK main thread.
    pub unsafe fn setup(&self, window: *mut c_void, cfg: &Config) {
        (self.init)(window);
        if let Ok(ns) = CString::new(cfg.namespace.as_str()) {
            (self.set_namespace)(window, ns.as_ptr());
        }
        (self.set_layer)(window, cfg.layer as c_int);
        (self.set_anchor)(window, Edge::Top as c_int, 1);
        for e in [Edge::Left, Edge::Right, Edge::Bottom] {
            (self.set_anchor)(window, e as c_int, 0);
        }
        (self.set_margin)(window, Edge::Top as c_int, cfg.margins.top);
        (self.set_margin)(window, Edge::Left as c_int, cfg.margins.left);
        (self.set_exclusive_zone)(window, 0);
        if !cfg.monitor.is_null() {
            (self.set_monitor)(window, cfg.monitor);
        }
        self.set_keyboard(window, false);
    }

    /// Keyboard on while the command bar is open, off on collapse.
    ///
    /// # Safety
    /// `window` must be the layer-shell `GtkWindow*` passed to `setup`.
    pub unsafe fn set_keyboard(&self, window: *mut c_void, want_keys: bool) {
        let mode = keyboard_mode(self.protocol_version(), want_keys);
        if let Some(f) = self.set_keyboard_mode {
            f(window, mode as c_int);
        } else if let Some(f) = self.set_keyboard_interactivity {
            f(window, (mode != KeyboardMode::None) as c_int);
        }
    }

    /// Update only the top margin (placement changed after a display change).
    ///
    /// # Safety
    /// Same as `set_keyboard`.
    pub unsafe fn set_top_margin(&self, window: *mut c_void, top: i32) {
        (self.set_margin)(window, Edge::Top as c_int, top);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keyboard_mode_by_protocol() {
        assert_eq!(keyboard_mode(Some(4), true), KeyboardMode::OnDemand);
        assert_eq!(keyboard_mode(Some(5), true), KeyboardMode::OnDemand);
        assert_eq!(keyboard_mode(Some(3), true), KeyboardMode::Exclusive);
        assert_eq!(keyboard_mode(None, true), KeyboardMode::Exclusive);
        assert_eq!(keyboard_mode(Some(4), false), KeyboardMode::None);
    }

    #[test]
    fn enum_values_match_the_c_header() {
        assert_eq!(Layer::Overlay as i32, 3);
        assert_eq!(Config::default().layer, Layer::Top, "Overlay would draw over full-screen video");
        assert_eq!(Edge::Top as i32, 2);
        assert_eq!(KeyboardMode::OnDemand as i32, 2);
    }
}
