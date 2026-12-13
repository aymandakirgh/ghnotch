//! Accessibility reads, as pure decisions over what the OS reported.

/// Reduce motion when "Animation effects" is off. `UISettings::AnimationsEnabled` is the
/// primary read; `SPI_GETCLIENTAREAANIMATION` is the second opinion. A read that failed
/// (`None`) never forces reduced motion on its own.
pub fn reduce_motion(animations_enabled: Option<bool>, client_area_animation: Option<bool>) -> bool {
    animations_enabled == Some(false) || client_area_animation == Some(false)
}

pub const HCF_HIGHCONTRASTON: u32 = 0x1;

pub fn high_contrast(flags: Option<u32>) -> bool {
    flags.is_some_and(|f| f & HCF_HIGHCONTRASTON != 0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reduce_motion_truth_table() {
        assert!(!reduce_motion(Some(true), Some(true)));
        assert!(reduce_motion(Some(false), Some(true)));
        assert!(reduce_motion(Some(true), Some(false)));
        assert!(reduce_motion(None, Some(false)));
        assert!(!reduce_motion(None, None));
        assert!(!reduce_motion(None, Some(true)));
    }

    #[test]
    fn high_contrast_flag() {
        assert!(high_contrast(Some(0x1 | 0x4)));
        assert!(!high_contrast(Some(0x4)));
        assert!(!high_contrast(None));
    }
}
