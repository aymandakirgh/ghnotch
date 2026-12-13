//! Full-screen verdict and the hide/show watcher. The island is hidden for real (`SW_HIDE`)
//! while a game or full-screen app covers its monitor, because a topmost overlay breaks
//! independent flip, and shown again without activation.

use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use crate::geom::Rect;
use crate::poll::IslandShared;

// QUERY_USER_NOTIFICATION_STATE values.
pub const QUNS_BUSY: i32 = 2;
pub const QUNS_RUNNING_D3D_FULL_SCREEN: i32 = 3;
pub const QUNS_PRESENTATION_MODE: i32 = 4;

/// The shell's own windows are full-screen-sized but must not hide the island.
pub fn is_shell_class(class: &str) -> bool {
    matches!(class, "Progman" | "WorkerW" | "Shell_TrayWnd" | "Shell_SecondaryTrayWnd")
}

pub fn notification_state_blocks(state: i32) -> bool {
    matches!(state, QUNS_BUSY | QUNS_RUNNING_D3D_FULL_SCREEN | QUNS_PRESENTATION_MODE)
}

pub struct Foreground<'a> {
    pub rect: Rect,
    pub class: &'a str,
    pub is_island: bool,
}

/// `notification_state` is `None` when the query failed.
pub fn is_fullscreen(notification_state: Option<i32>, fg: Option<Foreground<'_>>, monitor: &Rect) -> bool {
    if notification_state.is_some_and(notification_state_blocks) {
        return true;
    }
    match fg {
        Some(f) => !f.is_island && !is_shell_class(f.class) && f.rect.covers(monitor),
        None => false,
    }
}

pub trait FullscreenProbe {
    fn is_fullscreen(&mut self) -> bool;
}

pub trait VisibilitySink {
    /// `visible = false` hides (`SW_HIDE`); `true` shows with `SW_SHOWNOACTIVATE`.
    fn set_visible(&mut self, visible: bool);
}

/// Re-evaluates when `dirty` is raised (foreground-change event) and at least every second.
pub struct Watcher {
    visible: bool,
    since_check: Duration,
}

pub const TICK: Duration = Duration::from_millis(50);
pub const POLL: Duration = Duration::from_secs(1);

impl Watcher {
    pub fn new() -> Self {
        // Checks on the first tick; `visible` is what the window is assumed to be at start.
        Self { visible: true, since_check: POLL }
    }

    /// Returns the visibility change to apply, if any.
    pub fn tick<P: FullscreenProbe>(&mut self, probe: &mut P, dirty: &AtomicBool) -> Option<bool> {
        self.since_check += TICK;
        let forced = dirty.swap(false, Ordering::Relaxed);
        if !forced && self.since_check < POLL {
            return None;
        }
        self.since_check = Duration::ZERO;
        let want_visible = !probe.is_fullscreen();
        if want_visible != self.visible {
            self.visible = want_visible;
            Some(want_visible)
        } else {
            None
        }
    }
}

impl Default for Watcher {
    fn default() -> Self {
        Self::new()
    }
}

/// Blocking loop for a dedicated thread; returns when `stop` is set.
pub fn run<P: FullscreenProbe, V: VisibilitySink>(
    mut probe: P,
    mut sink: V,
    shared: &IslandShared,
    dirty: &AtomicBool,
    stop: &AtomicBool,
) {
    let mut w = Watcher::new();
    while !stop.load(Ordering::Relaxed) {
        if let Some(visible) = w.tick(&mut probe, dirty) {
            // Flag first so the cursor poll stops treating the window as clickable
            // before it disappears.
            shared.set_hidden(!visible);
            sink.set_visible(visible);
        }
        std::thread::sleep(TICK);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const MON: Rect = Rect::new(0, 0, 2560, 1440);

    fn fg(rect: Rect, class: &str) -> Option<Foreground<'_>> {
        Some(Foreground { rect, class, is_island: false })
    }

    #[test]
    fn d3d_busy_and_presentation_block() {
        for s in [2, 3, 4] {
            assert!(is_fullscreen(Some(s), None, &MON), "state {s}");
        }
        for s in [1, 5, 6, 7] {
            assert!(!is_fullscreen(Some(s), None, &MON), "state {s}");
        }
    }

    #[test]
    fn foreground_covering_the_monitor_hides() {
        assert!(is_fullscreen(Some(5), fg(MON, "UnrealWindow"), &MON));
        assert!(is_fullscreen(None, fg(Rect::new(-8, -8, 2568, 1448), "Chrome_WidgetWin_1"), &MON));
    }

    #[test]
    fn maximized_windows_below_the_taskbar_do_not_hide() {
        assert!(!is_fullscreen(Some(5), fg(Rect::new(0, 0, 2560, 1400), "Chrome_WidgetWin_1"), &MON));
    }

    #[test]
    fn shell_and_the_island_itself_never_hide_it() {
        assert!(!is_fullscreen(Some(5), fg(MON, "Progman"), &MON));
        assert!(!is_fullscreen(Some(5), fg(MON, "WorkerW"), &MON));
        let own = Some(Foreground { rect: MON, class: "x", is_island: true });
        assert!(!is_fullscreen(Some(5), own, &MON));
    }

    struct Probe(Vec<bool>);
    impl FullscreenProbe for Probe {
        fn is_fullscreen(&mut self) -> bool {
            self.0.remove(0)
        }
    }

    #[test]
    fn watcher_reports_only_transitions_and_honours_dirty() {
        let dirty = AtomicBool::new(false);
        let mut w = Watcher::new();
        let mut p = Probe(vec![false, true, true, false]);
        assert_eq!(w.tick(&mut p, &dirty), None, "visible stays visible");
        // Within the second nothing is probed until the event hook raises `dirty`.
        assert_eq!(w.tick(&mut p, &dirty), None);
        dirty.store(true, Ordering::Relaxed);
        assert_eq!(w.tick(&mut p, &dirty), Some(false));
        assert!(!dirty.load(Ordering::Relaxed));
        dirty.store(true, Ordering::Relaxed);
        assert_eq!(w.tick(&mut p, &dirty), None, "still full screen");
        dirty.store(true, Ordering::Relaxed);
        assert_eq!(w.tick(&mut p, &dirty), Some(true));
    }

    #[test]
    fn watcher_polls_once_a_second_without_events() {
        let dirty = AtomicBool::new(false);
        let mut w = Watcher::new();
        let mut p = Probe(vec![false, true]);
        assert_eq!(w.tick(&mut p, &dirty), None); // first tick probes
        let mut change = None;
        for _ in 0..(POLL.as_millis() / TICK.as_millis()) {
            if let Some(v) = w.tick(&mut p, &dirty) {
                change = Some(v);
            }
        }
        assert_eq!(change, Some(false));
    }
}
