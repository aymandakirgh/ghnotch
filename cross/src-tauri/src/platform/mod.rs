//! Per-OS window behaviour behind one trait, so the shared code never names an OS.
//! `linux.rs` and `windows.rs` hold the real implementations; other hosts get the no-op stub.

// Public: the app wiring calls their free functions (`start`, `prepare_window`, ...).
#[cfg(target_os = "linux")]
pub mod linux;
#[cfg(target_os = "windows")]
pub mod windows;

/// Screen rectangle in physical pixels.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
}

/// What the island window needs from the OS. Every method has a no-op default so a
/// platform only overrides what it implements.
pub trait Platform: Send + Sync {
    /// Work area of the monitor the island sits on (honours taskbar and panel struts).
    fn work_area(&self) -> Option<Rect> {
        None
    }
    /// True when a full-screen app or game covers the island's monitor.
    fn fullscreen_active(&self) -> bool {
        false
    }
    /// Reduce-motion preference from the OS, before OR-ing with the CSS media query.
    fn reduce_motion(&self) -> bool {
        false
    }
    /// High-contrast preference from the OS.
    fn high_contrast(&self) -> bool {
        false
    }
    /// Restrict pointer input to the island rect (`None` = whole window passes input).
    fn set_input_region(&self, _island: Option<Rect>) {}
}

/// Stub used until a platform slice replaces it, and on the macOS dev host.
#[derive(Debug, Default)]
pub struct NoopPlatform;

impl Platform for NoopPlatform {}

#[cfg(target_os = "windows")]
pub fn current() -> Box<dyn Platform> {
    Box::new(windows::WindowsPlatform)
}

#[cfg(target_os = "linux")]
pub fn current() -> Box<dyn Platform> {
    Box::new(linux::LinuxPlatform)
}

#[cfg(not(any(target_os = "windows", target_os = "linux")))]
pub fn current() -> Box<dyn Platform> {
    Box::new(NoopPlatform)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn noop_platform_reports_nothing() {
        let p = NoopPlatform;
        assert_eq!(p.work_area(), None);
        assert!(!p.fullscreen_active());
        assert!(!p.reduce_motion());
        assert!(!p.high_contrast());
    }
}
