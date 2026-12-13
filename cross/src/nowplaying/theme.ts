// Colours for the Now Playing surfaces, all from the palette tokens. In high contrast the island
// uses system colours and no accent (ARCHITECTURE 1.2).
import { palette, whiteAlpha } from "../tokens";
import { bodyLineHeight, fontStack, typeScale, type TypeRoleName } from "../ui/spacing.provisional";
import { cssColor, WHITE, type RGB } from "./artwork-color";

/**
 * Font settings of a type role. The line height is the body pitch, not 1: these lines sit in
 * overflow-hidden boxes (the marquee), where a tight box cuts descenders and tall scripts.
 */
export function roleStyle(role: TypeRoleName, color: string) {
  const r = typeScale[role];
  return {
    fontFamily: fontStack,
    fontSize: r.size,
    fontWeight: r.weight,
    fontVariantNumeric: r.mono ? "tabular-nums" : undefined,
    lineHeight: bodyLineHeight,
    color,
  } as const;
}

export interface NowPlayingColors {
  primary: string;
  secondary: string;
  tertiary: string;
  track: string;
  border: string;
  tileFill: string;
  /** The tint of bars and progress. */
  accent: string;
  /** The glow behind the card art; null when it should not be drawn. */
  glow: string | null;
}

export function nowPlayingColors(accent: RGB | null, highContrast: boolean): NowPlayingColors {
  const level = palette.level;
  if (highContrast) {
    return {
      primary: "CanvasText",
      secondary: "CanvasText",
      tertiary: "CanvasText",
      track: "GrayText",
      border: "ButtonText",
      tileFill: "Canvas",
      accent: "CanvasText",
      glow: null,
    };
  }
  const tint = cssColor(accent ?? WHITE);
  return {
    primary: whiteAlpha(level.textPrimary),
    secondary: whiteAlpha(level.textSecondary),
    tertiary: whiteAlpha(level.textTertiary),
    track: whiteAlpha(level.track),
    border: whiteAlpha(level.border),
    tileFill: whiteAlpha(level.tileFill),
    accent: tint,
    glow: tint,
  };
}
