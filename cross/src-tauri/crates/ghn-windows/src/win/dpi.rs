use windows::Win32::UI::HiDpi::{
    GetDpiForWindow, SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
};

use super::hwnd;
use crate::geom::scale_from_dpi;
use crate::Hwnd;

/// Per-monitor DPI v2. tao already does this at startup, so the call normally fails with
/// "access denied" (awareness is set once per process); that is the expected, harmless result.
pub fn ensure_per_monitor_v2() {
    // SAFETY: no pointers involved.
    let _ = unsafe { SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) };
}

/// Scale factor of the monitor the window is on (1.0 at 96 dpi).
pub fn scale_of_window(h: Hwnd) -> f64 {
    // SAFETY: plain query; returns 0 for an invalid handle.
    let dpi = unsafe { GetDpiForWindow(hwnd(h)) };
    if dpi == 0 { 1.0 } else { scale_from_dpi(dpi) }
}
