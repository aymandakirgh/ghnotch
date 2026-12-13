// The only file under src/nowplaying that may hold numeric literals (see no-literals.test.ts).
// Each value has no home in tokens.json yet: the Swift sources keep them as private statics on
// MarqueeLogic, NowPlayingVisualizer, NowPlayingSectionView and NowPlayingIslandViews, and the
// token generator does not read those files. Move them into the generator, then delete them here.

/** MarqueeLogic.speed, points per second. */
export const MARQUEE_SPEED = 30;
/** MarqueeLogic.hold, seconds the text rests at the start of each loop. */
export const MARQUEE_HOLD = 1.5;
/** MarqueeLogic.gap, blank run between the end of the text and its repeat. */
export const MARQUEE_GAP = 28;
/** MarqueeLogic.fadeWidth. */
export const MARQUEE_FADE = 10;
/** MarqueeLogic.overflows: a line within this much of the box counts as fitting. */
export const MARQUEE_SLACK = 0.5;
/** MarqueeLogic.fadesLeadingEdge threshold. */
export const MARQUEE_LEADING_FADE_AFTER = 0.5;

/** NowPlayingVisualizer.attack and .release. */
export const BAR_ATTACK = 0.55;
export const BAR_RELEASE = 0.18;
/** Bars at or below this height count as settled, so the frame loop can stop. */
export const BAR_SETTLED = 0.01;
export const BAR_COUNT = 4;
export const BAR_WIDTH = 3;
/** Resting heights (fraction of the bar box) used when motion is reduced and music plays. */
export const BAR_REDUCED_LEVELS = [0.5, 0.8, 0.6, 0.9] as const;

/** Collapsed wing art tile and the bar box beside it (Mac: tile 22, bars tile - 6). */
export const WING_TILE = 22;
export const BARS_HEIGHT = 16;
/** Card art size, spacing audit row 10 (64, on the grid). */
export const CARD_ART = 64;
/** Artwork corner radius as a fraction of the tile size (ArtworkTile). */
export const ART_RADIUS_RATIO = 0.22;
/** Blur radius of the glow behind the card art, in the cover's own colour. */
export const ART_GLOW_BLUR = 22;

/** Scrubber: hit frame, resting and active track heights (audit row 10; Mac 14, 4, 6). */
export const SCRUB_HIT = 14;
export const SCRUB_TRACK = 4;
export const SCRUB_TRACK_ACTIVE = 6;
/** Transport button frame, audit row 10 (44 x 24). */
export const TRANSPORT_W = 44;
export const TRANSPORT_H = 24;
/** Redraw rate of the scrubber while playing. */
export const SCRUB_FPS = 30;
export const MS_PER_SECOND = 1000;

/** Unit arithmetic for time labels, as NowPlayingLogic.timeLabel. */
export const SECONDS_PER_MINUTE = 60;
export const SECONDS_PER_HOUR = 3600;
/** Swift `String(format: "%d")` reads 32 bits; the oracle fixture records the wrap. */
export const INT_BITS = 32;
export const PAD_WIDTH = 2;

/** The longest position or duration accepted, 30 days (ghn-windows MAX_TRACK_SECS). */
export const MAX_TRACK_SECONDS = 30 * 86_400;

/** ArtworkColor: WCAG contrast the accent is lifted to, sample edge, step of the lift. */
export const ACCENT_MIN_CONTRAST = 4.5;
export const ACCENT_SAMPLE = 32;
export const ACCENT_STEP = 0.02;
export const BYTE_MAX = 255;
export const ACCENT_CACHE_MAX = 64;

/** NowPlayingVisualizer.targets: per-bar rates and phase offsets of the faux equalizer. */
export const VIS_FAST_BASE = 2.1;
export const VIS_FAST_STEP = 0.37;
export const VIS_PHASE_STEP = 1.7;
export const VIS_SLOW_BASE = 0.8;
export const VIS_SLOW_STEP = 0.11;
export const VIS_SLOW_PHASE = 0.9;
export const VIS_FLOOR = 0.15;
export const VIS_RANGE = 0.85;
export const VIS_SLOW_MEAN = 0.55;
export const VIS_SLOW_DEPTH = 0.45;

/** WCAG relative luminance and contrast (ArtworkRGB). */
export const WCAG_LINEAR_CUTOFF = 0.04045;
export const WCAG_LINEAR_DIVISOR = 12.92;
export const WCAG_OFFSET = 0.055;
export const WCAG_SCALE = 1.055;
export const WCAG_GAMMA = 2.4;
export const LUMA_RED = 0.2126;
export const LUMA_GREEN = 0.7152;
export const LUMA_BLUE = 0.0722;
export const CONTRAST_FLARE = 0.05;
export const HUE_SECTORS = 6;

/** Fraction of the track one arrow key press seeks (keyboard access to the scrubber). */
export const SCRUB_KEY_STEP = 0.05;
export const HUE_BLUE_OFFSET = 4;
/** RGBA bytes per pixel and the offset of alpha in them. */
export const RGBA_STRIDE = 4;
export const ALPHA_OFFSET = 3;
