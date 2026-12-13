use windows::Win32::Graphics::Dwm::{
    DwmSetWindowAttribute, DWMWA_WINDOW_CORNER_PREFERENCE, DWMWCP_DONOTROUND,
};
use windows::Win32::System::SystemInformation::OSVERSIONINFOW;
use windows::Wdk::System::SystemServices::RtlGetVersion;

use super::hwnd;
use crate::dwm::{corner_plan, CornerPlan};
use crate::Hwnd;

/// Windows build number, from `RtlGetVersion` (not `GetVersionEx`, which lies without a
/// manifest). `None` if the call fails.
pub fn os_build() -> Option<u32> {
    let mut v = OSVERSIONINFOW {
        dwOSVersionInfoSize: size_of::<OSVERSIONINFOW>() as u32,
        ..Default::default()
    };
    // SAFETY: `v` is a valid OSVERSIONINFOW with its size set.
    let status = unsafe { RtlGetVersion(&mut v) };
    status.is_ok().then_some(v.dwBuildNumber)
}

/// Turn DWM rounding off on Windows 11 so only the island's own radii show. Returns the plan
/// that was applied; on Windows 10 nothing is called.
pub fn apply_square_corners(h: Hwnd) -> CornerPlan {
    let plan = os_build().map_or(CornerPlan::SkipCall, corner_plan);
    if plan == CornerPlan::DoNotRound {
        let pref = DWMWCP_DONOTROUND;
        // SAFETY: the pointer and size describe one DWM_WINDOW_CORNER_PREFERENCE value.
        let _ = unsafe {
            DwmSetWindowAttribute(
                hwnd(h),
                DWMWA_WINDOW_CORNER_PREFERENCE,
                &pref as *const _ as *const core::ffi::c_void,
                size_of_val(&pref) as u32,
            )
        };
    }
    plan
}
