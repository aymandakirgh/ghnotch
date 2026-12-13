import type { CSSProperties, ReactNode, Ref } from "react";
import { BatteryIndicator } from "../battery/BatteryIndicator";
import type { BatterySnapshot } from "../battery/types";
import { formatDate, isoMinute, timeRuns, type HourCycle } from "../clock/format";
import { palette, whiteAlpha } from "../tokens";
import { trimToCaps } from "./Collapsed";
import { bodyLineHeight, fontStack, controlRadius, hairline, labelTracking, singleLine, spacing, typeScale, type TypeRoleName } from "./spacing.provisional";

/** Where later slices plug in; each renders its own placeholder when absent. */
export interface ExpandedSlots {
  commandBar?: ReactNode;
  nowPlaying?: ReactNode;
}

export interface ExpandedProps {
  date: Date;
  locale: string;
  hourCycle?: HourCycle | undefined;
  battery: BatterySnapshot;
  highContrast: boolean;
  /** Width of the panel column. It starts at the island's top: Windows and Linux have no notch to clear. */
  width: number;
  /** False while collapsed: laid out for measuring, but hidden from sight, pointer and AT. */
  active: boolean;
  slots?: ExpandedSlots;
  contentRef?: Ref<HTMLDivElement>;
}

const textStyle = (role: TypeRoleName): CSSProperties => ({
  fontSize: typeScale[role].size,
  fontWeight: typeScale[role].weight,
  fontVariantNumeric: typeScale[role].mono ? "tabular-nums" : "normal",
  lineHeight: singleLine,
});

/**
 * The panel below the notch band: clock, date and battery, then the command bar and, only while a
 * player has a session, the Now Playing section. Spacing is the audit's rhythm: section 12 around a divider, header 8 to its content,
 * bottom 24 to the last baseline, sides 16.
 */
export function Expanded({ date, locale, hourCycle, battery, highContrast, width, active, slots, contentRef }: ExpandedProps) {
  const ink = highContrast ? "CanvasText" : whiteAlpha(palette.level.textPrimary);
  const quiet = highContrast ? "CanvasText" : whiteAlpha(palette.level.textSecondary);
  const faint = highContrast ? "CanvasText" : whiteAlpha(palette.level.textTertiary);
  const rule = highContrast ? "ButtonText" : whiteAlpha(palette.level.hairline);

  const column: CSSProperties = {
    position: "absolute",
    top: 0,
    insetInline: 0,
    margin: "0 auto",
    width,
    boxSizing: "border-box",
    padding: `${spacing.panelTop}px ${spacing.panelSide}px ${spacing.panelBottom}px`,
    display: "flex",
    flexDirection: "column",
    fontFamily: fontStack,
    color: ink,
    outline: "none",
    visibility: active ? "visible" : "hidden",
    pointerEvents: active ? "auto" : "none",
  };
  const divider: CSSProperties = { height: hairline, background: rule, marginBlock: spacing.section, flex: "none" };
  const header: CSSProperties = {
    ...textStyle("label"),
    textTransform: "uppercase",
    letterSpacing: labelTracking,
    color: quiet,
    marginBottom: spacing.header,
    ...trimToCaps,
  };
  const field: CSSProperties = {
    ...textStyle("body"),
    lineHeight: bodyLineHeight,
    padding: `${spacing.controlV}px ${spacing.controlH}px`,
    borderRadius: controlRadius,
    background: highContrast ? "transparent" : whiteAlpha(palette.level.fillControl),
    border: highContrast ? `${hairline}px solid ButtonText` : "none",
    color: faint,
    minWidth: 0,
    overflow: "hidden",
    textOverflow: "ellipsis",
    whiteSpace: "nowrap",
  };

  return (
    <div ref={contentRef} data-part="expanded" lang={locale} tabIndex={-1} aria-hidden={!active} inert={!active} style={column}>
      <div data-part="status" style={{ display: "flex", alignItems: "baseline", justifyContent: "space-between", gap: spacing.group }}>
        <time
          dateTime={isoMinute(date)}
          data-part="clock"
          style={{ ...textStyle("display"), fontFamily: fontStack, whiteSpace: "nowrap", display: "inline-flex", alignItems: "baseline", gap: spacing.line }}
        >
          {timeRuns(date, locale, hourCycle).map((run, index) =>
            run.period ? (
              <span key={index} data-part="day-period" style={{ ...textStyle("caption"), color: quiet }}>{run.text.trim()}</span>
            ) : (
              <span key={index} style={{ whiteSpace: "pre" }}>{run.text}</span>
            )
          )}
        </time>
        <BatteryIndicator battery={battery} locale={locale} showRemaining highContrast={highContrast} />
      </div>
      <div
        data-part="date"
        style={{ ...textStyle("caption"), lineHeight: bodyLineHeight, color: quiet, marginTop: spacing.line, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}
      >
        {formatDate(date, locale)}
      </div>

      <div role="separator" style={divider} />

      <section data-slot="command-bar" aria-label="Command">
        {slots?.commandBar ?? <div style={field}>Ask or calculate</div>}
      </section>

      {slots?.nowPlaying ? (
        <>
          <div role="separator" style={divider} />
          <section data-slot="now-playing" aria-label="Now playing">
            <div style={header}>Now playing</div>
            {slots.nowPlaying}
          </section>
        </>
      ) : null}
    </div>
  );
}
