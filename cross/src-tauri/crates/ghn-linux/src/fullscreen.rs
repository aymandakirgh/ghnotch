//! Decision half of the X11 full-screen check. Pure; `x11.rs` reads the properties.

use crate::geometry::Rect;

/// `_NET_WM_STATE` is a list of atoms; full-screen when it holds `_NET_WM_STATE_FULLSCREEN`.
pub fn state_has_fullscreen(state: &[u32], fullscreen_atom: u32) -> bool {
    fullscreen_atom != 0 && state.contains(&fullscreen_atom)
}

/// The window belongs to the island's monitor when its centre is inside that monitor.
pub fn on_monitor(window: &Rect, monitor: &Rect) -> bool {
    let (cx, cy) = (window.x + window.w / 2, window.y + window.h / 2);
    cx >= monitor.x && cx < monitor.right() && cy >= monitor.y && cy < monitor.bottom()
}

/// Final answer: the active window is full-screen, and (when the island's monitor is known) on it.
pub fn island_hidden(is_fullscreen: bool, window: Option<&Rect>, monitor: Option<&Rect>) -> bool {
    match (is_fullscreen, window, monitor) {
        (false, ..) => false,
        (true, Some(w), Some(m)) => on_monitor(w, m),
        (true, ..) => true,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn atom_lookup() {
        assert!(state_has_fullscreen(&[3, 77, 9], 77));
        assert!(!state_has_fullscreen(&[3, 9], 77));
        assert!(!state_has_fullscreen(&[0], 0), "an unresolved atom must never match");
    }

    #[test]
    fn other_monitor_does_not_hide() {
        let left = Rect::new(0, 0, 1920, 1080);
        let right = Rect::new(1920, 0, 1920, 1080);
        let win_on_right = Rect::new(1920, 0, 1920, 1080);
        assert!(island_hidden(true, Some(&win_on_right), Some(&right)));
        assert!(!island_hidden(true, Some(&win_on_right), Some(&left)));
        assert!(!island_hidden(false, Some(&win_on_right), Some(&right)));
        assert!(island_hidden(true, None, Some(&left)));
        assert!(island_hidden(true, Some(&win_on_right), None));
    }
}
