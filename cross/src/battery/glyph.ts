// Drawing geometry of the battery glyph, in its own 24 x 12 box. It is artwork, not layout: the
// glyph is scaled to a symbolSize at the call site, so none of these numbers reach the page.
export const GLYPH_VIEWBOX = "0 0 24 12";
export const GLYPH_RATIO = 2;
export const GLYPH_BODY = { x: 0.5, y: 0.5, width: 20, height: 11, rx: 3 } as const;
export const GLYPH_CAP = { x: 21.5, y: 4, width: 2, height: 4, rx: 1 } as const;
export const GLYPH_FILL = { x: 2, y: 2, maxWidth: 17, height: 8, rx: 1.5 } as const;
export const PERCENT_MAX = 100;

// System red and green as the Mac's BatteryView uses them for low and charging.
export const LOW_COLOR = "#ff453a";
export const CHARGING_COLOR = "#30d158";
