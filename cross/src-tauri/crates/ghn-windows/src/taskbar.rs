//! Taskbar edge and island placement maths. `SHAppBarMessage` reports the edge and rect even
//! while the bar is auto-hidden, so one function covers both modes.

use crate::geom::Rect;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Edge {
    Left,
    Top,
    Right,
    Bottom,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TaskbarInfo {
    pub edge: Edge,
    pub rect: Rect,
    pub auto_hide: bool,
}

/// `ABE_*` constants from `APPBARDATA.uEdge`: 0 left, 1 top, 2 right, 3 bottom.
pub fn edge_from_abe(abe: u32) -> Option<Edge> {
    match abe {
        0 => Some(Edge::Left),
        1 => Some(Edge::Top),
        2 => Some(Edge::Right),
        3 => Some(Edge::Bottom),
        _ => None,
    }
}

/// Fallback when the edge field is missing: the side of `monitor` the bar hugs, judged by
/// its shape (wide and short is top or bottom, tall and narrow is left or right).
pub fn edge_from_rects(taskbar: &Rect, monitor: &Rect) -> Edge {
    if taskbar.width() >= taskbar.height() {
        if (taskbar.top - monitor.top).abs() <= (monitor.bottom - taskbar.bottom).abs() {
            Edge::Top
        } else {
            Edge::Bottom
        }
    } else if (taskbar.left - monitor.left).abs() <= (monitor.right - taskbar.right).abs() {
        Edge::Left
    } else {
        Edge::Right
    }
}

/// Y (physical px) for the island's top edge on `monitor`. Only a top taskbar that sits on
/// this monitor moves it: the island goes directly under the bar's full rect, auto-hidden or
/// not, so hovering the top edge never fights the taskbar reveal. Everything else is flush
/// with the monitor's top.
pub fn island_top(monitor: &Rect, taskbar: Option<&TaskbarInfo>) -> i32 {
    match taskbar {
        Some(t) if t.edge == Edge::Top && t.rect.intersects(monitor) => t.rect.bottom.max(monitor.top),
        _ => monitor.top,
    }
}

/// X for a window of `width` physical px, centred on the monitor (never on the work area, so a
/// side taskbar that auto-hides does not shift the island).
pub fn island_left(monitor: &Rect, width: i32) -> i32 {
    monitor.left + (monitor.width() - width) / 2
}

#[cfg(test)]
mod tests {
    use super::*;

    const MON: Rect = Rect::new(0, 0, 1920, 1080);

    fn bar(edge: Edge, rect: Rect, auto_hide: bool) -> TaskbarInfo {
        TaskbarInfo { edge, rect, auto_hide }
    }

    #[test]
    fn abe_values() {
        assert_eq!(edge_from_abe(0), Some(Edge::Left));
        assert_eq!(edge_from_abe(1), Some(Edge::Top));
        assert_eq!(edge_from_abe(2), Some(Edge::Right));
        assert_eq!(edge_from_abe(3), Some(Edge::Bottom));
        assert_eq!(edge_from_abe(9), None);
    }

    #[test]
    fn edge_from_shape() {
        assert_eq!(edge_from_rects(&Rect::new(0, 1040, 1920, 1080), &MON), Edge::Bottom);
        assert_eq!(edge_from_rects(&Rect::new(0, 0, 1920, 40), &MON), Edge::Top);
        assert_eq!(edge_from_rects(&Rect::new(0, 0, 60, 1080), &MON), Edge::Left);
        assert_eq!(edge_from_rects(&Rect::new(1860, 0, 1920, 1080), &MON), Edge::Right);
    }

    #[test]
    fn island_flush_unless_top_bar() {
        assert_eq!(island_top(&MON, None), 0);
        for (e, r) in [
            (Edge::Bottom, Rect::new(0, 1040, 1920, 1080)),
            (Edge::Left, Rect::new(0, 0, 60, 1080)),
            (Edge::Right, Rect::new(1860, 0, 1920, 1080)),
        ] {
            assert_eq!(island_top(&MON, Some(&bar(e, r, false))), 0);
        }
    }

    #[test]
    fn top_bar_pushes_island_under_it_even_when_auto_hidden() {
        let r = Rect::new(0, 0, 1920, 40);
        assert_eq!(island_top(&MON, Some(&bar(Edge::Top, r, false))), 40);
        // Auto-hidden bars report a thin 2 px strip in some builds, the full rect in others.
        assert_eq!(island_top(&MON, Some(&bar(Edge::Top, r, true))), 40);
    }

    #[test]
    fn top_bar_on_another_monitor_is_ignored() {
        let right_mon = Rect::new(1920, 0, 3840, 1080);
        let t = bar(Edge::Top, Rect::new(0, 0, 1920, 40), false);
        assert_eq!(island_top(&right_mon, Some(&t)), 0);
    }

    #[test]
    fn horizontal_centre_ignores_taskbar_and_negative_origin() {
        assert_eq!(island_left(&MON, 640), 640);
        let left_mon = Rect::new(-1920, 0, 0, 1080);
        assert_eq!(island_left(&left_mon, 640), -1920 + 640);
    }
}
