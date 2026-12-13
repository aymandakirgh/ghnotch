use windows::Win32::Foundation::POINT;
use windows::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, VK_LBUTTON, VK_RBUTTON};
use windows::Win32::UI::WindowsAndMessaging::{GetCursorPos, GetSystemMetrics, SM_SWAPBUTTON};

use crate::geom::Point;
use crate::poll::CursorSource;

/// Cursor and primary-button state straight from the OS, independent of which window has
/// the pointer (the island is click-through, so it gets no mouse messages when ignoring).
pub struct OsCursor;

impl CursorSource for OsCursor {
    fn cursor(&mut self) -> Option<Point> {
        let mut p = POINT::default();
        // SAFETY: `p` is a valid out pointer.
        unsafe { GetCursorPos(&mut p) }.ok()?;
        Some(Point { x: p.x, y: p.y })
    }

    fn left_down(&mut self) -> bool {
        // GetAsyncKeyState reports the physical button, so a swapped mouse needs VK_RBUTTON.
        // SAFETY: plain queries.
        let vk = if unsafe { GetSystemMetrics(SM_SWAPBUTTON) } != 0 { VK_RBUTTON } else { VK_LBUTTON };
        (unsafe { GetAsyncKeyState(vk.0 as i32) } as u16) & 0x8000 != 0
    }
}
