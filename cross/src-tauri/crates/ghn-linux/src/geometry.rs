//! Geometry helpers shared by the layer-shell and input-shape code. Pure.

/// Axis-aligned rect, top-left origin. Kept local (same shape as `ghn_core::placement::Rect`)
/// so this crate cross-checks for Linux on a Mac without ghn-core's TLS stack (`ring` needs a
/// C cross compiler).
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
}

/// Layer-shell margins in logical pixels (GTK units).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Margins {
    pub top: i32,
    pub left: i32,
}

/// Margins for an island window anchored to the top edge only.
///
/// The compositor already reserves its own panels (exclusive zone of a Sway bar, a KDE top
/// panel), so with `compositor_honours_zones` the top margin is 0 and only a placement that sits
/// below the monitor origin for another reason (a user offset) contributes. `placed` and
/// `monitor` are physical pixels; the result is logical.
pub fn margins_from_placement(monitor: &Rect, placed: &Rect, scale: f64, compositor_honours_zones: bool) -> Margins {
    let scale = if scale > 0.0 { scale } else { 1.0 };
    let top = if compositor_honours_zones { 0 } else { ((placed.y - monitor.y).max(0) as f64 / scale).round() as i32 };
    // Centred horizontally by the compositor when not anchored left/right, so no left margin.
    Margins { top, left: 0 }
}

/// Index of the GDK monitor whose logical origin matches `target` (physical rect, `scale`).
/// GDK reports logical geometry; tolerance absorbs rounding under fractional scales.
pub fn match_monitor(target: &Rect, scale: f64, candidates: &[Rect]) -> Option<usize> {
    let scale = if scale > 0.0 { scale } else { 1.0 };
    let (lx, ly) = ((target.x as f64 / scale).round() as i32, (target.y as f64 / scale).round() as i32);
    let close = |a: i32, b: i32| (a - b).abs() <= 1;
    candidates
        .iter()
        .position(|c| close(c.x, lx) && close(c.y, ly))
        // Single-scale setups where GDK already reports physical origins.
        .or_else(|| candidates.iter().position(|c| close(c.x, target.x) && close(c.y, target.y)))
}

/// Physical rect to GDK logical rect, rounded outward so the visible island is never clipped.
pub fn to_gdk_rect(r: &Rect, scale: f64) -> Rect {
    let scale = if scale > 0.0 { scale } else { 1.0 };
    let x0 = (r.x as f64 / scale).floor() as i32;
    let y0 = (r.y as f64 / scale).floor() as i32;
    let x1 = (r.right() as f64 / scale).ceil() as i32;
    let y1 = (r.bottom() as f64 / scale).ceil() as i32;
    Rect { x: x0, y: y0, w: x1 - x0, h: y1 - y0 }
}

/// Rects that stay clickable during an animation: start and end of the morph, so the pointer
/// never falls through the island while it grows or shrinks.
pub fn animation_shape(start: Rect, end: Rect) -> [Rect; 2] {
    [start, end]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn zones_honoured_means_no_top_margin() {
        let mon = Rect::new(0, 0, 1920, 1080);
        let placed = Rect::new(767, 32, 385, 700);
        assert_eq!(margins_from_placement(&mon, &placed, 1.0, true), Margins { top: 0, left: 0 });
        assert_eq!(margins_from_placement(&mon, &placed, 1.0, false).top, 32);
        assert_eq!(margins_from_placement(&mon, &placed, 2.0, false).top, 16);
    }

    #[test]
    fn margin_never_negative_and_scale_guarded() {
        let mon = Rect::new(0, 100, 1920, 1080);
        let placed = Rect::new(0, 50, 10, 10);
        assert_eq!(margins_from_placement(&mon, &placed, 0.0, false).top, 0);
    }

    #[test]
    fn monitor_matching() {
        let gdk = [Rect::new(0, 0, 1280, 720), Rect::new(1280, 0, 1280, 720)];
        // Second monitor at physical x 2560 with scale 2.
        assert_eq!(match_monitor(&Rect::new(2560, 0, 2560, 1440), 2.0, &gdk), Some(1));
        assert_eq!(match_monitor(&Rect::new(0, 0, 1920, 1080), 1.0, &gdk), Some(0));
        assert_eq!(match_monitor(&Rect::new(5000, 0, 10, 10), 1.0, &gdk), None);
    }

    #[test]
    fn gdk_rect_rounds_outward() {
        let r = to_gdk_rect(&Rect::new(5, 0, 185, 33), 1.5);
        // 5/1.5=3.33 -> 3, right 190/1.5=126.67 -> 127, bottom 33/1.5=22.
        assert_eq!(r, Rect::new(3, 0, 124, 22));
        assert_eq!(to_gdk_rect(&Rect::new(10, 20, 30, 40), 1.0), Rect::new(10, 20, 30, 40));
    }

    #[test]
    fn animation_covers_both_ends() {
        let a = Rect::new(0, 0, 185, 32);
        let b = Rect::new(0, 0, 380, 200);
        assert_eq!(animation_shape(a, b), [a, b]);
    }
}
