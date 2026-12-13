// Provisional: the token generator replaces this file with values read from NotchSpacing.swift and
// NotchType.swift once the polish branch merges. Values come from docs/design/spacing-audit.md
// sections 1.1 and 1.2 (CSS px, 4 px grid). Components import names from here and nowhere else.

export const scale = { xxs: 2, xs: 4, s: 8, m: 12, l: 16, xl: 24 } as const;

export const spacing = {
  panelSide: scale.l,
  panelTop: scale.m,
  panelBottom: scale.xl,
  section: scale.m,
  header: scale.s,
  row: scale.xs,
  line: scale.xxs,
  inline: scale.s,
  group: scale.m,
  controlH: scale.m,
  controlV: scale.s,
  iconColumn: scale.l,
  flankGap: scale.m,
  islandInset: scale.m,
} as const;

export interface TypeRole {
  size: number;
  weight: number;
  /** Tabular digits, so a changing number never changes the line's width. */
  mono: boolean;
}

// `menuBar` is 13 on the Mac (the system menu bar font). The cross-platform pill has no menu bar
// to match, so the same size is kept for the same ink gap to the island edge.
export const typeScale = {
  display: { size: 28, weight: 600, mono: true },
  menuBar: { size: 13, weight: 400, mono: true },
  title: { size: 14, weight: 600, mono: false },
  body: { size: 13, weight: 400, mono: false },
  callout: { size: 12, weight: 400, mono: false },
  label: { size: 11, weight: 600, mono: false },
  caption: { size: 11, weight: 500, mono: true },
  micro: { size: 10, weight: 400, mono: true },
} as const satisfies Record<string, TypeRole>;

export type TypeRoleName = keyof typeof typeScale;

/** Symbol sizes ride the same scale (spacing audit 1.2). */
export const symbolSize = { small: 11, regular: 13, prominent: 16, primary: 22 } as const;

/** One device pixel is drawn with non-scaling strokes; this is the stroke width in CSS px. */
export const hairline = 1;

// Windows 11 first, then the platform UI fonts. Mac stays on system-ui for dev in a browser.
export const fontStack = '"Segoe UI Variable Text", "Segoe UI", system-ui, -apple-system, sans-serif';

/** Line-height multiple for a single line that is vertically centred by its parent. */
export const singleLine = 1;
/** Multi-line body text pitch (audit: body is 13 with lineSpacing 3, about 18.3 px). */
export const bodyLineHeight = 1.4;

/** Section header tracking (audit 1.2: the only role with tracking). */
export const labelTracking = 0.5;

/** Inner control radius: the 22 radius of the island minus the 16 side inset (audit 1.1). */
export const controlRadius = 6;

/** Left offset that centres `inner` in `outer`. Lives here so halving is not a literal in components. */
export const centerOffset = (outer: number, inner: number): number => (outer - inner) / 2;

/** Action buttons of the answer row: copy and stop, each a square hit frame (audit row 5). */
export const actionHit = 20;
/** The streamed answer scrolls past this height (audit section 4) and fades its top edge. */
export const answerWindow = 168;
export const fadeEdge = scale.s;
/** The scroller's box: the 168 window plus the fade inset above and below it. */
export const answerBox = answerWindow + fadeEdge + fadeEdge;
/** Hint chip padding (audit row 14: 8 / 4 stays). */
export const chip = { h: scale.s, v: scale.xs } as const;
/** A local result is cut after this many lines (audit section 4). */
export const localResultLines = 2;
