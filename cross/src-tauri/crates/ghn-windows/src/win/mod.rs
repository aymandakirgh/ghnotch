//! Win32 and WinRT calls. Each function reads or applies one thing and hands the decision to
//! the cfg-free modules; none of this runs on the Mac, it is compile-checked for
//! `x86_64-pc-windows-msvc` and first executed on a Windows runner.

pub mod a11y;
pub mod cursor;
pub mod dpi;
pub mod dwm;
pub mod fullscreen;
pub mod monitor;
pub mod taskbar;
pub mod window;

use windows::Win32::Foundation::HWND;

use crate::Hwnd;

pub(crate) fn hwnd(h: Hwnd) -> HWND {
    HWND(h as *mut core::ffi::c_void)
}
