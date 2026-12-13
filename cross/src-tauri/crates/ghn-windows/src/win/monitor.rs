use windows::Win32::Foundation::POINT;
use windows::Win32::Graphics::Gdi::{
    GetMonitorInfoW, MonitorFromPoint, MonitorFromWindow, HMONITOR, MONITORINFO,
    MONITOR_DEFAULTTONEAREST, MONITOR_DEFAULTTOPRIMARY,
};

use super::hwnd;
use crate::geom::Rect;
use crate::Hwnd;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MonitorRects {
    /// Full monitor rect.
    pub monitor: Rect,
    /// Work area (taskbar excluded).
    pub work: Rect,
}

fn rects(h: HMONITOR) -> Option<MonitorRects> {
    let mut mi = MONITORINFO {
        cbSize: size_of::<MONITORINFO>() as u32,
        ..Default::default()
    };
    // SAFETY: `mi` is a valid MONITORINFO with cbSize set.
    if !unsafe { GetMonitorInfoW(h, &mut mi) }.as_bool() {
        return None;
    }
    let r = |r: windows::Win32::Foundation::RECT| Rect::new(r.left, r.top, r.right, r.bottom);
    Some(MonitorRects { monitor: r(mi.rcMonitor), work: r(mi.rcWork) })
}

pub fn primary() -> Option<MonitorRects> {
    // SAFETY: plain query, DEFAULTTOPRIMARY never returns null.
    rects(unsafe { MonitorFromPoint(POINT { x: 0, y: 0 }, MONITOR_DEFAULTTOPRIMARY) })
}

pub fn of_window(h: Hwnd) -> Option<MonitorRects> {
    // SAFETY: plain query on a handle the caller owns.
    rects(unsafe { MonitorFromWindow(hwnd(h), MONITOR_DEFAULTTONEAREST) })
}
