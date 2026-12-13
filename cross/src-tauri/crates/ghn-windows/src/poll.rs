//! The cursor poll: click-through outside the island, click-away to collapse, and the
//! focusable toggle. `PollState::step` is pure; `run` is the loop that feeds it from a
//! `CursorSource` and applies the result to a `PollSink`, so both are tested with fakes.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::Duration;

use crate::geom::{Point, Rect};

/// Within this many pixels of the island the poll runs at 60 Hz, else 10 Hz.
pub const NEAR_PX: f64 = 200.0;
pub const FAST: Duration = Duration::from_millis(16);
pub const SLOW: Duration = Duration::from_millis(100);

/// What the frontend and the full-screen watcher tell the poll. All of it is written from other
/// threads, so it is atomics plus one mutex.
#[derive(Debug, Default)]
pub struct IslandShared {
    island: Mutex<Option<Rect>>,
    expanded: AtomicBool,
    pinned: AtomicBool,
    hidden: AtomicBool,
}

impl IslandShared {
    /// Island rect in screen physical px; `None` means nothing is clickable.
    pub fn set_island(&self, r: Option<Rect>) {
        *self.island.lock().unwrap() = r;
    }
    pub fn island(&self) -> Option<Rect> {
        *self.island.lock().unwrap()
    }
    pub fn set_expanded(&self, v: bool) {
        self.expanded.store(v, Ordering::Relaxed);
    }
    pub fn expanded(&self) -> bool {
        self.expanded.load(Ordering::Relaxed)
    }
    /// Pinned while typing in the command bar: click-away must not collapse.
    pub fn set_pinned(&self, v: bool) {
        self.pinned.store(v, Ordering::Relaxed);
    }
    pub fn pinned(&self) -> bool {
        self.pinned.load(Ordering::Relaxed)
    }
    /// Set by the full-screen watcher while the window is `SW_HIDE`n.
    pub fn set_hidden(&self, v: bool) {
        self.hidden.store(v, Ordering::Relaxed);
    }
    pub fn hidden(&self) -> bool {
        self.hidden.load(Ordering::Relaxed)
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PollInput {
    pub cursor: Point,
    pub left_down: bool,
    pub island: Option<Rect>,
    pub expanded: bool,
    pub pinned: bool,
    pub hidden: bool,
}

/// Each field is `Some` only when it changed, so the sink is called on edges, not every tick.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct PollOutput {
    /// New value for `set_ignore_cursor_events`.
    pub ignore_cursor_events: Option<bool>,
    /// New value for window focusability.
    pub focusable: Option<bool>,
    /// The user clicked outside an expanded, unpinned island.
    pub collapse: bool,
}

#[derive(Debug, Default)]
pub struct PollState {
    ignoring: Option<bool>,
    focusable: bool,
    prev_down: bool,
}

impl PollState {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn step(&mut self, i: PollInput) -> PollOutput {
        let mut out = PollOutput::default();
        let down_edge = i.left_down && !self.prev_down;
        self.prev_down = i.left_down;

        let inside = !i.hidden && i.island.is_some_and(|r| r.contains(i.cursor));

        // Real pointer events only while the cursor is on the island; everything else falls
        // through to the window underneath.
        let want_ignore = !inside;
        if self.ignoring != Some(want_ignore) {
            self.ignoring = Some(want_ignore);
            out.ignore_cursor_events = Some(want_ignore);
        }

        let mut want_focusable = self.focusable;
        if i.expanded && !i.hidden {
            if down_edge && inside {
                want_focusable = true;
            }
            if down_edge && !inside && !i.pinned {
                out.collapse = true;
                want_focusable = false;
            }
        } else {
            // Collapsed (by Esc, pointer-leave, or us) or hidden: give focus handling back.
            want_focusable = false;
        }
        if want_focusable != self.focusable {
            self.focusable = want_focusable;
            out.focusable = Some(want_focusable);
        }
        out
    }

    /// How long to sleep before the next sample.
    pub fn interval(cursor: Point, island: Option<Rect>) -> Duration {
        match island {
            Some(r) if r.distance_to(cursor) <= NEAR_PX => FAST,
            _ => SLOW,
        }
    }
}

pub trait CursorSource {
    fn cursor(&mut self) -> Option<Point>;
    fn left_down(&mut self) -> bool;
}

pub trait PollSink {
    fn set_ignore_cursor_events(&mut self, ignore: bool);
    fn set_focusable(&mut self, focusable: bool);
    fn collapse(&mut self);
}

/// One sample: read, step, apply. Returns the sleep to use before the next one.
pub fn tick<S: CursorSource, K: PollSink>(
    state: &mut PollState,
    source: &mut S,
    sink: &mut K,
    shared: &IslandShared,
) -> Duration {
    let island = shared.island();
    let Some(cursor) = source.cursor() else {
        return SLOW;
    };
    let out = state.step(PollInput {
        cursor,
        left_down: source.left_down(),
        island,
        expanded: shared.expanded(),
        pinned: shared.pinned(),
        hidden: shared.hidden(),
    });
    if let Some(v) = out.ignore_cursor_events {
        sink.set_ignore_cursor_events(v);
    }
    if let Some(v) = out.focusable {
        sink.set_focusable(v);
    }
    if out.collapse {
        sink.collapse();
    }
    PollState::interval(cursor, island)
}

/// Blocking loop for a dedicated thread; returns when `stop` is set.
pub fn run<S: CursorSource, K: PollSink>(
    mut source: S,
    mut sink: K,
    shared: &IslandShared,
    stop: &AtomicBool,
) {
    let mut state = PollState::new();
    while !stop.load(Ordering::Relaxed) {
        let wait = tick(&mut state, &mut source, &mut sink, shared);
        std::thread::sleep(wait);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ISLAND: Rect = Rect::new(100, 0, 300, 40);
    const IN: Point = Point { x: 150, y: 10 };
    const OUT: Point = Point { x: 900, y: 600 };

    fn inp(cursor: Point, down: bool, expanded: bool) -> PollInput {
        PollInput { cursor, left_down: down, island: Some(ISLAND), expanded, pinned: false, hidden: false }
    }

    #[test]
    fn first_sample_reports_ignore_then_only_edges() {
        let mut s = PollState::new();
        assert_eq!(s.step(inp(OUT, false, false)).ignore_cursor_events, Some(true));
        assert_eq!(s.step(inp(OUT, false, false)).ignore_cursor_events, None);
        assert_eq!(s.step(inp(IN, false, false)).ignore_cursor_events, Some(false));
        assert_eq!(s.step(inp(IN, false, false)).ignore_cursor_events, None);
        assert_eq!(s.step(inp(OUT, false, false)).ignore_cursor_events, Some(true));
    }

    #[test]
    fn first_sample_inside_island_does_not_ignore() {
        let mut s = PollState::new();
        assert_eq!(s.step(inp(IN, false, false)).ignore_cursor_events, Some(false));
    }

    #[test]
    fn no_island_or_hidden_means_click_through() {
        let mut s = PollState::new();
        let mut i = inp(IN, false, false);
        i.island = None;
        assert_eq!(s.step(i).ignore_cursor_events, Some(true));
        let mut s = PollState::new();
        let mut i = inp(IN, false, false);
        i.hidden = true;
        assert_eq!(s.step(i).ignore_cursor_events, Some(true));
    }

    #[test]
    fn click_inside_expanded_island_makes_window_focusable_then_collapse_returns_it() {
        let mut s = PollState::new();
        s.step(inp(IN, false, true));
        let o = s.step(inp(IN, true, true));
        assert_eq!(o.focusable, Some(true));
        assert!(!o.collapse);
        // Held button is not a new click.
        assert_eq!(s.step(inp(IN, true, true)).focusable, None);
        // Frontend collapses (Esc): focus handling is handed back.
        assert_eq!(s.step(inp(IN, false, false)).focusable, Some(false));
    }

    #[test]
    fn click_away_collapses_only_on_the_press_edge() {
        let mut s = PollState::new();
        s.step(inp(OUT, false, true));
        let o = s.step(inp(OUT, true, true));
        assert!(o.collapse);
        assert!(!s.step(inp(OUT, true, true)).collapse, "held button must not retrigger");
        s.step(inp(OUT, false, true));
        assert!(s.step(inp(OUT, true, true)).collapse, "next press is a new click");
    }

    #[test]
    fn click_away_ignored_when_collapsed_or_pinned() {
        let mut s = PollState::new();
        assert!(!s.step(inp(OUT, true, false)).collapse);
        let mut s = PollState::new();
        s.step(inp(OUT, false, true));
        let mut i = inp(OUT, true, true);
        i.pinned = true;
        assert!(!s.step(i).collapse);
    }

    #[test]
    fn button_already_down_when_island_expands_is_not_a_click() {
        let mut s = PollState::new();
        s.step(inp(OUT, true, false));
        assert!(!s.step(inp(OUT, true, true)).collapse);
    }

    #[test]
    fn click_away_hands_focus_back() {
        let mut s = PollState::new();
        s.step(inp(IN, false, true));
        assert_eq!(s.step(inp(IN, true, true)).focusable, Some(true));
        s.step(inp(OUT, false, true));
        let o = s.step(inp(OUT, true, true));
        assert!(o.collapse);
        assert_eq!(o.focusable, Some(false));
    }

    #[test]
    fn interval_is_fast_near_and_slow_far() {
        assert_eq!(PollState::interval(IN, Some(ISLAND)), FAST);
        assert_eq!(PollState::interval(Point { x: 300 + 199, y: 20 }, Some(ISLAND)), FAST);
        assert_eq!(PollState::interval(Point { x: 300 + 400, y: 20 }, Some(ISLAND)), SLOW);
        assert_eq!(PollState::interval(IN, None), SLOW);
    }

    #[derive(Default)]
    struct Fake {
        pos: Vec<Point>,
        down: Vec<bool>,
        log: Vec<String>,
    }
    impl CursorSource for Fake {
        fn cursor(&mut self) -> Option<Point> {
            if self.pos.is_empty() { None } else { Some(self.pos.remove(0)) }
        }
        fn left_down(&mut self) -> bool {
            self.down.remove(0)
        }
    }
    struct Sink<'a>(&'a mut Vec<String>);
    impl PollSink for Sink<'_> {
        fn set_ignore_cursor_events(&mut self, v: bool) {
            self.0.push(format!("ignore={v}"));
        }
        fn set_focusable(&mut self, v: bool) {
            self.0.push(format!("focusable={v}"));
        }
        fn collapse(&mut self) {
            self.0.push("collapse".into());
        }
    }

    #[test]
    fn tick_drives_the_sink_from_shared_state() {
        let shared = IslandShared::default();
        shared.set_island(Some(ISLAND));
        shared.set_expanded(true);
        let mut src = Fake { pos: vec![IN, IN, OUT, OUT], down: vec![false, true, false, true], log: vec![] };
        let mut log = Vec::new();
        let mut st = PollState::new();
        for _ in 0..4 {
            tick(&mut st, &mut src, &mut Sink(&mut log), &shared);
        }
        assert_eq!(log, ["ignore=false", "focusable=true", "ignore=true", "focusable=false", "collapse"]);
        assert!(src.log.is_empty());
    }

    #[test]
    fn missing_cursor_sample_backs_off() {
        let shared = IslandShared::default();
        let mut src = Fake::default();
        let mut log = Vec::new();
        let d = tick(&mut PollState::new(), &mut src, &mut Sink(&mut log), &shared);
        assert_eq!(d, SLOW);
        assert!(log.is_empty());
    }
}
