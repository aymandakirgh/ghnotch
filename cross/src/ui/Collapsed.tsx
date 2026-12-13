import type { CSSProperties } from "react";
import { BatteryIndicator } from "../battery/BatteryIndicator";
import type { BatterySnapshot } from "../battery/types";
import { formatTime, isoMinute, type HourCycle } from "../clock/format";
import { motion, palette, whiteAlpha } from "../tokens";
import { fontStack, singleLine, spacing, typeScale } from "./spacing.provisional";

export interface CollapsedProps {
  date: Date;
  locale: string;
  hourCycle?: HourCycle | undefined;
  battery: BatterySnapshot;
  highContrast: boolean;
  /** Expanded: the status row shows the same time and battery, so the band steps aside. */
  receded?: boolean;
  reduceMotion?: boolean;
  /** The notch band this strip fills: width of the pill, height of the band. */
  width: number;
  height: number;
}

// Trims the line box to cap height and baseline, so centring puts the digits (not the leading) on
// the band's middle. Engines without it fall back to the line box, within half a pixel.
export const trimToCaps = { textBox: "trim-both cap alphabetic" } as CSSProperties;

/**
 * Time at the left inset, battery at the right inset, inside the pill. The time is left-anchored
 * and the battery right-anchored, so a digit more ("9:59" to "10:00") grows toward the middle and
 * the gap to the island edge never moves. With no battery the time keeps its place.
 */
export function Collapsed({ date, locale, hourCycle, battery, highContrast, receded = false, reduceMotion = false, width, height }: CollapsedProps) {
  const strip: CSSProperties = {
    position: "absolute",
    top: 0,
    insetInline: 0,
    margin: "0 auto",
    width,
    height,
    boxSizing: "border-box",
    paddingInline: spacing.flankGap,
    display: "flex",
    alignItems: "center",
    justifyContent: "space-between",
    fontFamily: fontStack,
    fontSize: typeScale.menuBar.size,
    fontWeight: typeScale.menuBar.weight,
    fontVariantNumeric: "tabular-nums",
    lineHeight: singleLine,
    color: highContrast ? "CanvasText" : whiteAlpha(palette.level.textPrimary),
    whiteSpace: "nowrap",
    pointerEvents: "none",
    userSelect: "none",
    opacity: receded ? 0 : 1,
    transition: reduceMotion ? "none" : `opacity ${motion.tuning.microDuration}s ease-out`,
  };
  return (
    <div data-part="collapsed" lang={locale} aria-hidden={receded} style={strip}>
      <time data-part="time" dateTime={isoMinute(date)} style={trimToCaps}>
        {formatTime(date, locale, hourCycle)}
      </time>
      <BatteryIndicator battery={battery} locale={locale} highContrast={highContrast} />
    </div>
  );
}
