import type { CSSProperties } from "react";
import { palette, whiteAlpha } from "../tokens";
import { fontStack, hairline, spacing, symbolSize, typeScale, type TypeRoleName } from "../ui/spacing.provisional";
import { batteryLabel, formatPercent, timeDescription } from "./format";
import { CHARGING_COLOR, GLYPH_BODY, GLYPH_CAP, GLYPH_FILL, GLYPH_RATIO, GLYPH_VIEWBOX, LOW_COLOR, PERCENT_MAX } from "./glyph";
import { isLow, type BatterySnapshot } from "./types";

export interface BatteryIndicatorProps {
  battery: BatterySnapshot;
  locale: string;
  /** Type role of the percentage; the glyph takes the matching symbol size. */
  role?: TypeRoleName;
  glyph?: keyof typeof symbolSize;
  /** Adds the "1:25 left" line after the percentage. */
  showRemaining?: boolean;
  /** Canvas colours and no tint under forced colours. */
  highContrast?: boolean;
}

/** Glyph, percentage and optional remaining time. Renders nothing without a battery. */
export function BatteryIndicator({
  battery,
  locale,
  role = "menuBar",
  glyph = "regular",
  showRemaining = false,
  highContrast = false,
}: BatteryIndicatorProps) {
  if (!battery.hasBattery) return null;
  const tint = highContrast
    ? "CanvasText"
    : isLow(battery)
    ? LOW_COLOR
    : battery.isCharging
    ? CHARGING_COLOR
    : whiteAlpha(palette.level.textPrimary);
  const type = typeScale[role];
  const height = symbolSize[glyph];
  const remaining = showRemaining ? timeDescription(battery) : null;
  const fill = (Math.min(Math.max(battery.percent, 0), PERCENT_MAX) / PERCENT_MAX) * GLYPH_FILL.maxWidth;

  const group: CSSProperties = {
    display: "inline-flex",
    alignItems: "center",
    gap: spacing.inline,
    fontFamily: fontStack,
    fontSize: type.size,
    fontWeight: type.weight,
    fontVariantNumeric: "tabular-nums",
    color: tint,
    whiteSpace: "nowrap",
  };

  return (
    <span role="img" aria-label={batteryLabel(battery, locale)} data-part="battery" style={group}>
      <svg
        aria-hidden="true"
        viewBox={GLYPH_VIEWBOX}
        width={height * GLYPH_RATIO}
        height={height}
        style={{ flex: "none", display: "block" }}
      >
        <rect {...GLYPH_BODY} fill="none" stroke="currentColor" strokeWidth={hairline} opacity={highContrast ? 1 : palette.level.textSecondary} />
        <rect {...GLYPH_CAP} fill="currentColor" opacity={highContrast ? 1 : palette.level.textSecondary} />
        <rect x={GLYPH_FILL.x} y={GLYPH_FILL.y} height={GLYPH_FILL.height} rx={GLYPH_FILL.rx} width={fill} fill="currentColor" />
      </svg>
      <span data-part="battery-percent" style={{ lineHeight: 1 }}>{formatPercent(battery.percent, locale)}</span>
      {remaining && (
        <span data-part="battery-remaining" style={{ fontSize: typeScale.micro.size, opacity: palette.level.textSecondary, lineHeight: 1 }}>
          {remaining}
        </span>
      )}
    </span>
  );
}
