//! Where the island window goes (ARCHITECTURE 1, 1.1, 1.2). Pure arithmetic on integers.
//!
//! Units: every rect and every result is in the unit the platform reports for the monitor.
//! On Windows and tao that is physical pixels, and `scale` is `Monitor::scale_factor()`. On
//! Linux the work area is in logical coordinates, so callers pass `scale = 1.0` there. The
//! window is centred on the monitor, never on the work area, so a side taskbar that
//! auto-hides does not move the island.

/// Axis-aligned rect, origin at the top left. Origins can be negative (monitor left of or
/// above the primary).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

impl Rect {
    pub const fn new(x: i32, y: i32, w: i32, h: i32) -> Self {
        Rect { x, y, w, h }
    }
    pub fn right(&self) -> i32 {
        self.x + self.w
    }
    pub fn bottom(&self) -> i32 {
        self.y + self.h
    }
    pub fn intersects(&self, o: &Rect) -> bool {
        self.x < o.right() && o.x < self.right() && self.y < o.bottom() && o.y < self.bottom()
    }
}

/// Logical size, before the monitor's scale factor.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LogicalSize {
    pub w: f64,
    pub h: f64,
}

/// Collapsed pill: `NotchGeometry.fallbackWidth` x `fallbackHeight` on the Mac.
pub const PILL: LogicalSize = LogicalSize { w: 185.0, h: 32.0 };
/// Minimum expanded width, `NotchLayout.Metrics.expandedWidth`.
pub const EXPANDED_WIDTH: f64 = 380.0;
/// Expanded height cap as a share of the work area, `expandedHeightFraction`.
pub const EXPANDED_HEIGHT_FRACTION: f64 = 0.6;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Edge {
    Left,
    Top,
    Right,
    Bottom,
}

/// What `ABM_GETTASKBARPOS` and `ABM_GETSTATE` report.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Taskbar {
    pub edge: Edge,
    /// The full rect, reported even while the bar is auto-hidden.
    pub rect: Rect,
    pub auto_hide: bool,
}

/// One monitor as the placement sees it.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MonitorGeometry {
    pub rect: Rect,
    /// Area left after panels and struts; `None` when the platform has none (Windows path).
    pub work_area: Option<Rect>,
    pub scale: f64,
}

/// Round to the device pixel grid, so 125 % and 175 % stay crisp.
pub fn to_physical(logical: f64, scale: f64) -> i32 {
    (logical * scale).round() as i32
}

pub fn physical_size(size: LogicalSize, scale: f64) -> (i32, i32) {
    (to_physical(size.w, scale), to_physical(size.h, scale))
}

/// Envelope of the window, in logical units: wide enough for the expanded island, tall enough
/// for the collapsed height plus 60 % of the work area (`NotchLayout.panelFrame`). Sized once
/// per display change, never during an animation.
pub fn envelope_logical(work_area_logical_height: f64) -> LogicalSize {
    LogicalSize {
        w: EXPANDED_WIDTH.max(PILL.w),
        h: PILL.h + EXPANDED_HEIGHT_FRACTION * work_area_logical_height,
    }
}

fn centred_x(monitor: &Rect, width: i32) -> i32 {
    // div_euclid keeps the odd pixel on the same side for negative origins as for positive.
    monitor.x + (monitor.w - width).div_euclid(2)
}

/// Windows: top left corner of the envelope.
///
/// Bottom, left and right taskbars (and no taskbar): the monitor's top edge. A top taskbar on
/// this monitor: directly below its full rect, auto-hidden or not, so hovering the top edge
/// never fights the taskbar reveal.
pub fn place_windows(monitor: &MonitorGeometry, taskbar: Option<&Taskbar>, envelope: LogicalSize) -> Rect {
    let (w, h) = physical_size(envelope, monitor.scale);
    let mut y = monitor.rect.y;
    if let Some(tb) = taskbar {
        if tb.edge == Edge::Top && tb.rect.intersects(&monitor.rect) {
            y = y.max(tb.rect.bottom());
        }
    }
    Rect { x: centred_x(&monitor.rect, w), y, w, h }
}

/// Linux: top of the work area, which already honours struts (GNOME top bar, KDE top panel).
/// A bottom or side panel leaves the top at the monitor edge. Falls back to the monitor rect
/// when the work area is unknown.
pub fn place_linux(monitor: &MonitorGeometry, envelope: LogicalSize) -> Rect {
    let (w, h) = physical_size(envelope, monitor.scale);
    let area = monitor.work_area.unwrap_or(monitor.rect);
    // Never above the monitor even if a compositor reports a work area that spills out.
    let y = area.y.max(monitor.rect.y);
    Rect { x: centred_x(&monitor.rect, w), y, w, h }
}

/// The visible pill, top centre inside the envelope. Used for the click-through rect.
pub fn pill_rect(envelope: &Rect, scale: f64) -> Rect {
    let (w, h) = physical_size(PILL, scale);
    Rect { x: envelope.x + (envelope.w - w).div_euclid(2), y: envelope.y, w, h }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DPIS: [f64; 5] = [1.0, 1.25, 1.5, 1.75, 2.0];

    fn mon(x: i32, y: i32, w: i32, h: i32, scale: f64) -> MonitorGeometry {
        MonitorGeometry { rect: Rect::new(x, y, w, h), work_area: None, scale }
    }

    fn env() -> LogicalSize {
        envelope_logical(1000.0)
    }

    #[test]
    fn envelope_matches_mac_panel_frame() {
        let e = envelope_logical(1000.0);
        assert_eq!(e.w, 380.0);
        assert_eq!(e.h, 32.0 + 600.0);
    }

    #[test]
    fn pill_is_185_by_32_logical() {
        assert_eq!((PILL.w, PILL.h), (185.0, 32.0));
    }

    #[test]
    fn every_dpi_is_centred_on_the_top_edge_with_whole_pixels() {
        for s in DPIS {
            // A 1920x1080 logical desktop scaled to physical pixels.
            let m = mon(0, 0, (1920.0 * s) as i32, (1080.0 * s) as i32, s);
            let r = place_windows(&m, None, env());
            assert_eq!(r.y, 0, "scale {s}");
            assert_eq!(r.w, to_physical(380.0, s), "scale {s}");
            assert_eq!(r.h, to_physical(env().h, s), "scale {s}");
            let left = r.x - m.rect.x;
            let right = m.rect.right() - r.right();
            assert!((left - right).abs() <= 1, "scale {s}: {left} vs {right}");
            let p = pill_rect(&r, s);
            assert_eq!((p.w, p.h), (to_physical(185.0, s), to_physical(32.0, s)), "scale {s}");
            assert_eq!(p.y, r.y);
            assert!(p.x >= r.x && p.right() <= r.right());
        }
    }

    #[test]
    fn known_physical_values_at_125_and_175() {
        let m125 = mon(0, 0, 2400, 1350, 1.25);
        assert_eq!(physical_size(PILL, 1.25), (231, 40));
        assert_eq!(place_windows(&m125, None, env()).x, (2400 - 475) / 2);
        // 185 * 1.75 = 323.75 rounds to 324, 32 * 1.75 = 56
        assert_eq!(physical_size(PILL, 1.75), (324, 56));
    }

    #[test]
    fn mixed_dpi_monitors_each_use_their_own_scale() {
        let primary = mon(0, 0, 1920, 1080, 1.0);
        let right = mon(1920, 0, 3840, 2160, 2.0);
        let a = place_windows(&primary, None, env());
        let b = place_windows(&right, None, env());
        assert_eq!((a.w, b.w), (380, 760));
        assert_eq!(a.x, (1920 - 380) / 2);
        assert_eq!(b.x, 1920 + (3840 - 760) / 2);
        assert_eq!((a.y, b.y), (0, 0));
    }

    #[test]
    fn negative_origin_left_and_above() {
        let left = mon(-2560, 0, 2560, 1440, 1.5);
        let above = mon(0, -1080, 1920, 1080, 1.0);
        let l = place_windows(&left, None, env());
        assert_eq!(l.w, 570);
        assert_eq!(l.x, -2560 + (2560 - 570) / 2);
        assert!(l.x >= -2560 && l.right() <= 0);
        let a = place_windows(&above, None, env());
        assert_eq!(a.y, -1080);
        assert_eq!(a.x, (1920 - 380) / 2);
    }

    #[test]
    fn negative_origin_with_an_odd_leftover_pixel_stays_inside() {
        let m = mon(-1921, -3, 1921, 1080, 1.0);
        let r = place_windows(&m, None, env());
        assert!(r.x >= m.rect.x && r.right() <= m.rect.right());
        assert_eq!(r.y, -3);
    }

    fn taskbar(edge: Edge, rect: Rect, auto_hide: bool) -> Taskbar {
        Taskbar { edge, rect, auto_hide }
    }

    #[test]
    fn bottom_left_right_taskbars_leave_the_island_at_the_monitor_top() {
        let m = mon(0, 0, 1920, 1080, 1.0);
        let bars = [
            taskbar(Edge::Bottom, Rect::new(0, 1040, 1920, 40), false),
            taskbar(Edge::Left, Rect::new(0, 0, 60, 1080), false),
            taskbar(Edge::Right, Rect::new(1860, 0, 60, 1080), false),
        ];
        let plain = place_windows(&m, None, env());
        for tb in bars {
            for hide in [false, true] {
                let tb = Taskbar { auto_hide: hide, ..tb };
                assert_eq!(place_windows(&m, Some(&tb), env()), plain, "{:?}", tb);
            }
        }
    }

    #[test]
    fn side_taskbar_never_shifts_the_horizontal_centre() {
        let m = mon(0, 0, 1920, 1080, 1.0);
        let shown = taskbar(Edge::Left, Rect::new(0, 0, 60, 1080), false);
        let hidden = taskbar(Edge::Left, Rect::new(0, 0, 60, 1080), true);
        assert_eq!(
            place_windows(&m, Some(&shown), env()).x,
            place_windows(&m, Some(&hidden), env()).x
        );
    }

    #[test]
    fn top_taskbar_pushes_the_island_below_its_full_rect_shown_or_hidden() {
        let m = mon(0, 0, 3840, 2160, 2.0);
        for hide in [false, true] {
            let tb = taskbar(Edge::Top, Rect::new(0, 0, 3840, 96), hide);
            assert_eq!(place_windows(&m, Some(&tb), env()).y, 96);
        }
    }

    #[test]
    fn top_taskbar_on_another_monitor_is_ignored() {
        let m = mon(1920, 0, 1920, 1080, 1.0);
        let tb = taskbar(Edge::Top, Rect::new(0, 0, 1920, 40), false);
        assert_eq!(place_windows(&m, Some(&tb), env()).y, 0);
    }

    #[test]
    fn top_taskbar_on_a_monitor_with_negative_origin() {
        let m = mon(-1920, -1080, 1920, 1080, 1.0);
        let tb = taskbar(Edge::Top, Rect::new(-1920, -1080, 1920, 40), false);
        assert_eq!(place_windows(&m, Some(&tb), env()).y, -1040);
    }

    fn linux(rect: Rect, work: Rect, scale: f64) -> MonitorGeometry {
        MonitorGeometry { rect, work_area: Some(work), scale }
    }

    #[test]
    fn gnome_32px_top_strut_puts_the_island_below_the_bar() {
        let m = linux(Rect::new(0, 0, 1920, 1080), Rect::new(0, 32, 1920, 1048), 1.0);
        let r = place_linux(&m, env());
        assert_eq!(r.y, 32);
        assert_eq!(r.x, (1920 - 380) / 2);
    }

    #[test]
    fn kde_bottom_panel_keeps_the_island_at_y_zero() {
        let m = linux(Rect::new(0, 0, 1920, 1080), Rect::new(0, 0, 1920, 1032), 1.0);
        assert_eq!(place_linux(&m, env()).y, 0);
    }

    #[test]
    fn kde_top_panel_and_side_panel() {
        let top = linux(Rect::new(0, 0, 1920, 1080), Rect::new(0, 44, 1920, 1036), 1.0);
        assert_eq!(place_linux(&top, env()).y, 44);
        // A side panel narrows the work area but the island stays centred on the monitor.
        let side = linux(Rect::new(0, 0, 1920, 1080), Rect::new(60, 0, 1860, 1080), 1.0);
        assert_eq!(place_linux(&side, env()).x, (1920 - 380) / 2);
    }

    #[test]
    fn linux_second_monitor_with_negative_origin_and_strut() {
        let m = linux(Rect::new(-1920, -100, 1920, 1080), Rect::new(-1920, -68, 1920, 1048), 1.0);
        let r = place_linux(&m, env());
        assert_eq!(r.y, -68);
        assert_eq!(r.x, -1920 + (1920 - 380) / 2);
    }

    #[test]
    fn linux_without_work_area_uses_the_monitor_and_clamps_a_spilling_one() {
        let bare = mon(0, 0, 1920, 1080, 1.0);
        assert_eq!(place_linux(&bare, env()).y, 0);
        let spill = linux(Rect::new(0, 0, 1920, 1080), Rect::new(0, -10, 1920, 1090), 1.0);
        assert_eq!(place_linux(&spill, env()).y, 0);
    }

    #[test]
    fn linux_hidpi_integer_scale() {
        let m = linux(Rect::new(0, 0, 3840, 2160), Rect::new(0, 64, 3840, 2096), 2.0);
        let r = place_linux(&m, envelope_logical(1048.0));
        assert_eq!((r.w, r.y), (760, 64));
    }
}
