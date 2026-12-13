//! Which displays host the island. Port of the Mac `DisplaySelection`, with `PrimaryOnly`
//! replacing `builtInOnly` (ARCHITECTURE 1.1 and 1.2).

use crate::placement::Rect;

/// Settings > Displays.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum ShowOnDisplays {
    #[default]
    PrimaryOnly,
    All,
}

/// What the selection needs to know about a monitor; the platform layer maps real monitors in.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DisplayDescriptor {
    /// The OS primary (Windows primary, X11 RandR primary). Wayland often reports none.
    pub is_primary: bool,
    /// Monitor rect in the virtual desktop, used to find the monitor at the origin.
    pub rect: Rect,
}

impl DisplayDescriptor {
    pub fn at_origin(&self) -> bool {
        self.rect.x == 0 && self.rect.y == 0
    }
}

/// Indices of the monitors that get an island window.
///
/// `PrimaryOnly` falls back from the primary, to the monitor at the origin (the Wayland case
/// and a Windows desktop whose primary flag is missing), to the first monitor, so the island
/// never silently vanishes. A monitor left of or above the primary has a negative origin and
/// is never mistaken for the origin one.
pub fn target_indices(displays: &[DisplayDescriptor], mode: ShowOnDisplays) -> Vec<usize> {
    if displays.is_empty() {
        return Vec::new();
    }
    match mode {
        ShowOnDisplays::All => (0..displays.len()).collect(),
        ShowOnDisplays::PrimaryOnly => {
            let pick = displays
                .iter()
                .position(|d| d.is_primary)
                .or_else(|| displays.iter().position(|d| d.at_origin()))
                .unwrap_or(0);
            vec![pick]
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn d(is_primary: bool, x: i32, y: i32) -> DisplayDescriptor {
        DisplayDescriptor { is_primary, rect: Rect { x, y, w: 1920, h: 1080 } }
    }

    #[test]
    fn empty_list_has_no_targets() {
        assert!(target_indices(&[], ShowOnDisplays::All).is_empty());
        assert!(target_indices(&[], ShowOnDisplays::PrimaryOnly).is_empty());
    }

    #[test]
    fn all_returns_every_monitor() {
        let ds = [d(false, -1920, 0), d(true, 0, 0), d(false, 1920, 0)];
        assert_eq!(target_indices(&ds, ShowOnDisplays::All), vec![0, 1, 2]);
    }

    #[test]
    fn primary_wins_even_with_a_negative_origin_neighbour() {
        let ds = [d(false, -1920, 0), d(true, 0, 0)];
        assert_eq!(target_indices(&ds, ShowOnDisplays::PrimaryOnly), vec![1]);
    }

    #[test]
    fn primary_flag_beats_origin() {
        let ds = [d(false, 0, 0), d(true, 1920, 0)];
        assert_eq!(target_indices(&ds, ShowOnDisplays::PrimaryOnly), vec![1]);
    }

    #[test]
    fn no_primary_falls_back_to_the_monitor_at_origin() {
        let ds = [d(false, -1920, -200), d(false, 1920, 0), d(false, 0, 0)];
        assert_eq!(target_indices(&ds, ShowOnDisplays::PrimaryOnly), vec![2]);
    }

    #[test]
    fn no_primary_and_no_origin_falls_back_to_the_first() {
        let ds = [d(false, -1920, -200), d(false, 1920, 40)];
        assert_eq!(target_indices(&ds, ShowOnDisplays::PrimaryOnly), vec![0]);
    }

    #[test]
    fn default_mode_is_primary_only() {
        assert_eq!(ShowOnDisplays::default(), ShowOnDisplays::PrimaryOnly);
    }
}
