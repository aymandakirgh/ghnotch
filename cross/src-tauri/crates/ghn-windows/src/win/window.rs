use windows::Win32::Foundation::HWND;
use windows::Win32::UI::WindowsAndMessaging::{
    GetWindowLongPtrW, SetWindowLongPtrW, SetWindowPos, ShowWindow, GWL_EXSTYLE, HWND_TOPMOST,
    SWP_FRAMECHANGED, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SWP_NOZORDER, SW_HIDE,
    SW_SHOWNOACTIVATE, WS_EX_APPWINDOW, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW,
};

use super::hwnd;
use crate::Hwnd;

fn ex_style(h: HWND) -> isize {
    // SAFETY: plain query.
    unsafe { GetWindowLongPtrW(h, GWL_EXSTYLE) }
}

fn set_ex_style(h: HWND, v: isize) {
    // SAFETY: only the extended-style bits of a window the caller owns change.
    unsafe { SetWindowLongPtrW(h, GWL_EXSTYLE, v) };
}

/// Never in Alt-Tab or the taskbar, never activated by a click: `WS_EX_TOOLWINDOW` drops it
/// from Alt-Tab, `WS_EX_NOACTIVATE` stops activation, `WS_EX_APPWINDOW` (which would force a
/// taskbar button) is cleared. Tauri's `skip_taskbar` and `focusable(false)` already set most
/// of this; restating it makes the result independent of creation order.
pub fn apply_island_styles(h: Hwnd) {
    let w = hwnd(h);
    let v = (ex_style(w) | WS_EX_TOOLWINDOW.0 as isize | WS_EX_NOACTIVATE.0 as isize)
        & !(WS_EX_APPWINDOW.0 as isize);
    set_ex_style(w, v);
    // SAFETY: flags only ask for a style refresh, no move, size, z-order change or activation.
    let _ = unsafe {
        SetWindowPos(w, None, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED)
    };
}

/// Toggle focusability on the raw window: focusable (NOACTIVATE cleared) while the command
/// bar takes typing, non-focusable otherwise. The caller still calls Tauri's `set_focus()`
/// after enabling it.
pub fn set_focusable(h: Hwnd, focusable: bool) {
    let w = hwnd(h);
    let flag = WS_EX_NOACTIVATE.0 as isize;
    let v = if focusable { ex_style(w) & !flag } else { ex_style(w) | flag };
    set_ex_style(w, v);
}

pub fn hide(h: Hwnd) {
    // SAFETY: plain call on a window the caller owns.
    let _ = unsafe { ShowWindow(hwnd(h), SW_HIDE) };
}

/// Show again after a full-screen hide without taking focus, and re-assert topmost because
/// a full-screen app may have raised itself above us. Not tao's `show()`, which only avoids
/// activation when its own marker is set.
pub fn show_no_activate(h: Hwnd) {
    let w = hwnd(h);
    // SAFETY: plain calls on a window the caller owns.
    unsafe {
        let _ = ShowWindow(w, SW_SHOWNOACTIVATE);
        let _ = SetWindowPos(w, Some(HWND_TOPMOST), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
}
