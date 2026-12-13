// Port of NotchLayout.swift, IslandGeometry.swift (sizes and radii only; the spring arithmetic
// belongs to src/motion) and NotchGeometry's fallback. Every size comes from tokens.
//
// Coordinates are CSS-style: origin top-left, y grows downward. On Windows and Linux there is no
// notch, so the island is the Mac's no-notch pill (fallbackWidth x fallbackHeight) and the flank
// strips are gone: time (left) and battery (right) live inside the collapsed pill (ARCHITECTURE 8.1).
import { islandStyle, layout as layoutTokens, type IslandStyleName } from "../tokens";
import { isAIAnswerPeek } from "../state/ai";
import { isNowPlayingPeek } from "../state/nowplaying";
import type { NotchState } from "../state/types";

export interface Size {
  width: number;
  height: number;
}

export interface Rect extends Size {
  x: number;
  y: number;
}

export type Metrics = typeof layoutTokens.metrics;

export interface IslandGeometry extends Size {
  topLeft: number;
  topRight: number;
  bottomLeft: number;
  bottomRight: number;
  shoulder: number;
}

/** What the collapsed pill draws; `battery` is null when the machine has none. */
export interface PillContent {
  time: Rect;
  battery: Rect | null;
}

export const fallbackWidth = layoutTokens.fallbackWidth;
export const fallbackHeight = layoutTokens.fallbackHeight;

/** Row-layout peeks (track change, finished answer) hug a content row below the notch band. */
export function usesRowLayout(state: NotchState): boolean {
  return state.kind === "peek" && (isNowPlayingPeek(state.id) || isAIAnswerPeek(state.id));
}

function styleName(state: NotchState): IslandStyleName {
  switch (state.kind) {
    case "collapsed":
      return "collapsed";
    case "peek":
    case "hud":
    case "activity":
      return "transient";
    case "expanded":
      return "expanded";
  }
}

const finiteOrZero = (value: number): number => (Number.isFinite(value) ? Math.max(0, value) : 0);

/** NaN becomes 0; +Infinity is kept so the cap clamps it; negatives floor at 0. */
function sanitizedContentHeight(value: number): number {
  return Number.isNaN(value) ? 0 : Math.max(value, 0);
}

export interface LayoutOptions {
  /** Work area of the display hosting the island (excludes taskbar or top bar). */
  workArea: Rect;
  metrics?: Metrics;
  /** Collapsed height and width; default to the pill's token size. */
  notch?: Size;
}

export interface SizeOptions {
  /** User override for the collapsed width (Settings). Non-positive values are ignored. */
  override?: number | undefined;
  /** Measured expanded content height. */
  contentHeight?: number;
  /** Natural width of the longer text line of a row-layout peek. */
  peekTextWidth?: number;
}

export class NotchLayout {
  readonly workArea: Rect;
  readonly metrics: Metrics;
  readonly notchHeight: number;
  private readonly baseNotchWidth: number;

  constructor(options: LayoutOptions) {
    this.workArea = options.workArea;
    this.metrics = options.metrics ?? layoutTokens.metrics;
    this.baseNotchWidth = options.notch?.width ?? fallbackWidth;
    this.notchHeight = options.notch?.height ?? fallbackHeight;
  }

  notchWidth(override?: number): number {
    return override !== undefined && override > 0 ? override : this.baseNotchWidth;
  }

  /** Upper bound for the expanded content height. */
  get maxExpandedContentHeight(): number {
    return Math.floor(this.workArea.height * this.metrics.expandedHeightFraction);
  }

  private expandedPanelWidth(override?: number): number {
    return Math.max(this.metrics.expandedWidth, this.notchWidth(override));
  }

  /**
   * The one pre-sized window envelope: wide enough for the expanded surface, tall enough for the
   * collapsed height plus the expanded content cap, centred on the work area, flush with its top.
   */
  panelFrame(override?: number): Rect {
    const width = Math.max(this.notchWidth(override), this.expandedPanelWidth(override));
    const height = this.notchHeight + this.maxExpandedContentHeight;
    return {
      x: this.workArea.x + this.workArea.width / 2 - width / 2,
      y: this.workArea.y,
      width,
      height,
    };
  }

  /** Width of each wing of a transient island. */
  wingWidth(state: NotchState): number {
    switch (state.kind) {
      case "activity":
        return this.metrics.activityWingWidth;
      case "peek":
        return this.metrics.peekWingWidth;
      case "hud":
      case "collapsed":
      case "expanded":
        return this.metrics.transientWingWidth;
    }
  }

  /** Size of the drawn island for a state. */
  islandSize(state: NotchState, options: SizeOptions = {}): Size {
    const notchWidth = this.notchWidth(options.override);
    const panelWidth = this.panelFrame(options.override).width;

    if (state.kind === "collapsed") return { width: notchWidth, height: this.notchHeight };
    if (usesRowLayout(state)) return this.nowPlayingPeekSize(options.peekTextWidth ?? 0, options.override);
    if (state.kind === "expanded") {
      const width = Math.min(this.expandedPanelWidth(options.override), panelWidth);
      const content = Math.min(sanitizedContentHeight(options.contentHeight ?? 0), this.maxExpandedContentHeight);
      return { width, height: this.notchHeight + content };
    }
    return {
      width: Math.min(notchWidth + 2 * this.wingWidth(state), panelWidth),
      height: this.notchHeight + this.metrics.transientExtraHeight,
    };
  }

  /**
   * The track-change and answer peek: the notch band on top and a row below it. The width hugs the
   * row, never narrower than the notch plus `peekMinWing` a side, never wider than `peekMaxWidth` or
   * the panel.
   */
  nowPlayingPeekSize(textWidth: number, override?: number): Size {
    const m = this.metrics;
    const panelWidth = this.panelFrame(override).width;
    const text = Number.isFinite(textWidth) ? Math.max(0, textWidth) : 0;
    const content = 2 * m.peekInset + m.peekArtSize + m.peekArtGap + text;
    const lowest = Math.min(this.notchWidth(override) + 2 * m.peekMinWing, panelWidth);
    const highest = Math.max(lowest, Math.min(m.peekMaxWidth, panelWidth));
    return {
      width: Math.min(Math.max(content, lowest), highest),
      height: this.notchHeight + m.peekRowHeight,
    };
  }

  /** The drawn island: `islandSize` plus the per-state radii, clamped to half the shorter side. */
  islandGeometry(state: NotchState, options: SizeOptions = {}): IslandGeometry {
    const size = this.islandSize(state, options);
    const style = islandStyle(styleName(state));
    const width = finiteOrZero(size.width);
    const height = finiteOrZero(size.height);
    const limit = Math.min(width, height) / 2;
    const radius = (value: number): number => Math.min(finiteOrZero(value), limit);
    return {
      width,
      height,
      topLeft: radius(style.topLeft),
      topRight: radius(style.topRight),
      bottomLeft: radius(style.bottomLeft),
      bottomRight: radius(style.bottomRight),
      shoulder: radius(style.shoulder),
    };
  }

  /** The island's rect inside the panel: top-anchored, horizontally centred. */
  islandRect(state: NotchState, options: SizeOptions = {}): Rect {
    const panel = this.panelFrame(options.override);
    const size = this.islandSize(state, options);
    return { x: Math.round((panel.width - size.width) / 2), y: 0, width: size.width, height: size.height };
  }

  /**
   * Time at the left inset and battery at the right inset of the collapsed pill, relative to the
   * island. Each slot is one half of the pill minus the corner radius; with no battery the right
   * slot is dropped and the time keeps its place.
   */
  pillContent(hasBattery: boolean, override?: number): PillContent {
    const width = this.notchWidth(override);
    const inset = islandStyle("collapsed").bottomLeft;
    const half = width / 2;
    const slot = Math.max(0, half - inset);
    return {
      time: { x: inset, y: 0, width: slot, height: this.notchHeight },
      battery: hasBattery ? { x: half, y: 0, width: slot, height: this.notchHeight } : null,
    };
  }
}
