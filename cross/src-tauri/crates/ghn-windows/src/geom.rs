//! Screen geometry in physical pixels, same shape as Win32 `RECT` (right and bottom exclusive).

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Point {
    pub x: i32,
    pub y: i32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Rect {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

impl Rect {
    pub const fn new(left: i32, top: i32, right: i32, bottom: i32) -> Self {
        Self { left, top, right, bottom }
    }

    pub fn width(&self) -> i32 {
        self.right - self.left
    }

    pub fn height(&self) -> i32 {
        self.bottom - self.top
    }

    pub fn is_empty(&self) -> bool {
        self.width() <= 0 || self.height() <= 0
    }

    pub fn contains(&self, p: Point) -> bool {
        p.x >= self.left && p.x < self.right && p.y >= self.top && p.y < self.bottom
    }

    pub fn intersects(&self, o: &Rect) -> bool {
        !self.is_empty()
            && !o.is_empty()
            && self.left < o.right
            && o.left < self.right
            && self.top < o.bottom
            && o.top < self.bottom
    }

    /// True when `self` spans all of `o`.
    pub fn covers(&self, o: &Rect) -> bool {
        !o.is_empty()
            && self.left <= o.left
            && self.top <= o.top
            && self.right >= o.right
            && self.bottom >= o.bottom
    }

    /// Distance from `p` to the rect (0 inside), straight-line, in pixels.
    pub fn distance_to(&self, p: Point) -> f64 {
        let dx = if p.x < self.left {
            self.left - p.x
        } else if p.x >= self.right {
            p.x - (self.right - 1)
        } else {
            0
        };
        let dy = if p.y < self.top {
            self.top - p.y
        } else if p.y >= self.bottom {
            p.y - (self.bottom - 1)
        } else {
            0
        };
        ((dx as f64).powi(2) + (dy as f64).powi(2)).sqrt()
    }

    /// A rect given in CSS pixels relative to the window's top-left, moved to screen space.
    /// Device pixels are rounded to the nearest integer so 125 % and 175 % stay aligned.
    pub fn from_css(window_origin: Point, css_x: f64, css_y: f64, css_w: f64, css_h: f64, scale: f64) -> Rect {
        let l = window_origin.x + (css_x * scale).round() as i32;
        let t = window_origin.y + (css_y * scale).round() as i32;
        let r = window_origin.x + ((css_x + css_w) * scale).round() as i32;
        let b = window_origin.y + ((css_y + css_h) * scale).round() as i32;
        Rect::new(l, t, r, b)
    }
}

/// Scale factor for a DPI value (96 is 100 %).
pub fn scale_from_dpi(dpi: u32) -> f64 {
    dpi as f64 / 96.0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn contains_is_half_open() {
        let r = Rect::new(10, 10, 20, 20);
        assert!(r.contains(Point { x: 10, y: 10 }));
        assert!(r.contains(Point { x: 19, y: 19 }));
        assert!(!r.contains(Point { x: 20, y: 15 }));
        assert!(!r.contains(Point { x: 9, y: 15 }));
    }

    #[test]
    fn distance_zero_inside_and_euclidean_outside() {
        let r = Rect::new(0, 0, 100, 50);
        assert_eq!(r.distance_to(Point { x: 50, y: 10 }), 0.0);
        assert_eq!(r.distance_to(Point { x: 99 + 3, y: 49 + 4 }), 5.0);
        assert_eq!(r.distance_to(Point { x: -200, y: 10 }), 200.0);
    }

    #[test]
    fn covers_and_intersects() {
        let mon = Rect::new(-1920, 0, 0, 1080);
        assert!(Rect::new(-1920, 0, 0, 1080).covers(&mon));
        assert!(Rect::new(-1930, -10, 10, 1090).covers(&mon));
        assert!(!Rect::new(-1920, 0, 0, 1040).covers(&mon));
        assert!(!Rect::new(0, 0, 1920, 1080).intersects(&mon));
        assert!(Rect::new(-100, 0, 100, 40).intersects(&mon));
    }

    #[test]
    fn css_rect_rounds_to_device_pixels() {
        // 125 %: a 185 x 32 pill at css (227.5, 0) in a window at (-1920, 0).
        let r = Rect::from_css(Point { x: -1920, y: 0 }, 227.5, 0.0, 185.0, 32.0, 1.25);
        assert_eq!(r, Rect::new(-1920 + 284, 0, -1920 + 284 + 232, 40));
        assert_eq!(scale_from_dpi(120), 1.25);
        assert_eq!(scale_from_dpi(192), 2.0);
    }
}
