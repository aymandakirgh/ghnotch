use std::sync::atomic::{AtomicBool, Ordering};

use windows::Win32::Foundation::{HWND, RECT};
use windows::Win32::UI::Accessibility::{SetWinEventHook, UnhookWinEvent, HWINEVENTHOOK};
use windows::Win32::UI::Shell::SHQueryUserNotificationState;
use windows::Win32::UI::WindowsAndMessaging::{
    DispatchMessageW, GetClassNameW, GetForegroundWindow, GetMessageW, GetWindowRect,
    TranslateMessage, EVENT_SYSTEM_FOREGROUND, MSG, WINEVENT_OUTOFCONTEXT,
};

use super::{hwnd, monitor};
use crate::fullscreen::{is_fullscreen, Foreground, FullscreenProbe, VisibilitySink};
use crate::geom::Rect;
use crate::Hwnd;

/// Raised by the foreground-change hook, drained by the watcher.
pub static FOREGROUND_CHANGED: AtomicBool = AtomicBool::new(false);

/// Asks the OS about the island's monitor. `island` is excluded from the verdict.
pub struct OsProbe {
    pub island: Hwnd,
}

impl FullscreenProbe for OsProbe {
    fn is_fullscreen(&mut self) -> bool {
        let Some(m) = monitor::of_window(self.island).or_else(monitor::primary) else {
            return false;
        };
        // SAFETY: plain query, no pointers.
        let state = unsafe { SHQueryUserNotificationState() }.ok().map(|s| s.0);

        // SAFETY: plain query.
        let fg = unsafe { GetForegroundWindow() };
        let mut rect = RECT::default();
        let mut buf = [0u16; 64];
        let have = !fg.is_invalid()
            // SAFETY: valid out pointers of the sizes the calls expect.
            && unsafe { GetWindowRect(fg, &mut rect) }.is_ok();
        let n = if have { unsafe { GetClassNameW(fg, &mut buf) } } else { 0 };
        let class = String::from_utf16_lossy(&buf[..n.max(0) as usize]);
        let fg = have.then(|| Foreground {
            rect: Rect::new(rect.left, rect.top, rect.right, rect.bottom),
            class: &class,
            is_island: fg == hwnd(self.island),
        });
        is_fullscreen(state, fg, &m.monitor)
    }
}

/// Applies the watcher's verdict with the no-activation show.
pub struct OsVisibility {
    pub island: Hwnd,
}

impl VisibilitySink for OsVisibility {
    fn set_visible(&mut self, visible: bool) {
        if visible {
            super::window::show_no_activate(self.island);
        } else {
            super::window::hide(self.island);
        }
    }
}

unsafe extern "system" fn on_foreground(
    _hook: HWINEVENTHOOK,
    _event: u32,
    _hwnd: HWND,
    _id_object: i32,
    _id_child: i32,
    _thread: u32,
    _time: u32,
) {
    FOREGROUND_CHANGED.store(true, Ordering::Relaxed);
}

/// Installs the `EVENT_SYSTEM_FOREGROUND` hook and pumps messages (an out-of-context hook only
/// fires on a thread that runs a message loop). Blocks until the loop ends; run it on its own
/// thread.
pub fn pump_foreground_hook() {
    // SAFETY: the callback has the WINEVENTPROC signature and touches only a static atomic.
    let hook = unsafe {
        SetWinEventHook(
            EVENT_SYSTEM_FOREGROUND,
            EVENT_SYSTEM_FOREGROUND,
            None,
            Some(on_foreground),
            0,
            0,
            WINEVENT_OUTOFCONTEXT,
        )
    };
    if hook.is_invalid() {
        return;
    }
    let mut msg = MSG::default();
    // SAFETY: standard message loop on this thread.
    unsafe {
        while GetMessageW(&mut msg, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        let _ = UnhookWinEvent(hook);
    }
}
