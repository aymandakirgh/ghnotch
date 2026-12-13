//! Corner handling. The island draws its own radii, so DWM must not round or shadow the
//! envelope. Windows 11 (build >= 22000) honours `DWMWA_WINDOW_CORNER_PREFERENCE`; Windows 10
//! does not know the attribute, so there the only protection is the square, shadow-less
//! window Tauri already creates and the call is skipped.

pub const WIN11_FIRST_BUILD: u32 = 22000;
pub const WIN10_1809_BUILD: u32 = 17763;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CornerPlan {
    /// `DwmSetWindowAttribute(DWMWA_WINDOW_CORNER_PREFERENCE, DWMWCP_DONOTROUND)`.
    DoNotRound,
    /// Nothing to call; the window is already square.
    SkipCall,
}

pub fn is_windows_11(build: u32) -> bool {
    build >= WIN11_FIRST_BUILD
}

pub fn corner_plan(build: u32) -> CornerPlan {
    if is_windows_11(build) {
        CornerPlan::DoNotRound
    } else {
        CornerPlan::SkipCall
    }
}

/// GSMTC needs 1809; the island itself would run earlier but Now Playing would not.
pub fn meets_minimum(build: u32) -> bool {
    build >= WIN10_1809_BUILD
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn build_numbers_pick_the_plan() {
        assert_eq!(corner_plan(22000), CornerPlan::DoNotRound);
        assert_eq!(corner_plan(26100), CornerPlan::DoNotRound);
        assert_eq!(corner_plan(21999), CornerPlan::SkipCall);
        assert_eq!(corner_plan(19045), CornerPlan::SkipCall);
        assert!(!is_windows_11(19045));
        assert!(meets_minimum(17763));
        assert!(!meets_minimum(17134));
    }
}
