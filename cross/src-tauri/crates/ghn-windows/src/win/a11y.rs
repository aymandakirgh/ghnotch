use core::ffi::c_void;

use windows::Win32::UI::WindowsAndMessaging::{
    SystemParametersInfoW, SPI_GETCLIENTAREAANIMATION, SPI_GETHIGHCONTRAST,
    SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS,
};
use windows::Win32::UI::Accessibility::HIGHCONTRASTW;
use windows::UI::ViewManagement::UISettings;

use crate::a11y::{high_contrast, reduce_motion};

fn animations_enabled() -> Option<bool> {
    UISettings::new().ok()?.AnimationsEnabled().ok()
}

fn client_area_animation() -> Option<bool> {
    let mut on: i32 = 1;
    // SAFETY: `on` is a 4-byte BOOL, the size SPI_GETCLIENTAREAANIMATION writes.
    unsafe {
        SystemParametersInfoW(
            SPI_GETCLIENTAREAANIMATION,
            0,
            Some(&mut on as *mut i32 as *mut c_void),
            SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
        )
    }
    .ok()
    .map(|_| on != 0)
}

/// "Animation effects" is off in Settings > Accessibility > Visual effects.
pub fn reduce_motion_now() -> bool {
    reduce_motion(animations_enabled(), client_area_animation())
}

pub fn high_contrast_now() -> bool {
    let mut hc = HIGHCONTRASTW {
        cbSize: size_of::<HIGHCONTRASTW>() as u32,
        ..Default::default()
    };
    // SAFETY: `hc` is a valid HIGHCONTRASTW with cbSize set, as SPI_GETHIGHCONTRAST requires.
    let ok = unsafe {
        SystemParametersInfoW(
            SPI_GETHIGHCONTRAST,
            hc.cbSize,
            Some(&mut hc as *mut HIGHCONTRASTW as *mut c_void),
            SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
        )
    }
    .is_ok();
    high_contrast(ok.then_some(hc.dwFlags.0))
}
