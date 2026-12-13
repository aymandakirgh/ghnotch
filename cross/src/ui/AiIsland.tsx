// What the AI shows on the collapsed island: the orb while an answer is on its way, and the
// answer-ready peek that follows it.
import type { CSSProperties } from "react";
import { AI_PEEK_CAPTION } from "../state";
import { roleStyle } from "../nowplaying/theme";
import { layout, palette, whiteAlpha } from "../tokens";
import { FILL } from "./constants";
import { AiOrb } from "./AiOrb";
import { spacing, symbolSize } from "./spacing.provisional";

export interface AiActivityProps {
  /** Height of the pill's band; the orb is centred in it. */
  height: number;
  pulse: number;
  orbSize: number;
  highContrast?: boolean;
  reduceMotion?: boolean;
}

/** The orb in the left wing, `islandInset` from the island side (audit row 8). */
export function AiActivity({ height, pulse, orbSize, highContrast = false, reduceMotion = false }: AiActivityProps) {
  return (
    <div
      data-part="ai-activity"
      style={{
        boxSizing: "border-box",
        width: FILL,
        height,
        paddingInline: spacing.islandInset,
        display: "flex",
        alignItems: "center",
        pointerEvents: "none",
        userSelect: "none",
      }}
    >
      <AiOrb size={orbSize} pulse={pulse} running highContrast={highContrast} reduceMotion={reduceMotion} />
    </div>
  );
}

export interface AiPeekProps {
  /** Height of the notch band above the row; it stays empty. */
  bandHeight: number;
  firstLine: string;
  highContrast?: boolean;
  reduceMotion?: boolean;
}

/** The finished-answer peek: the orb as the tile, the first line over the caption. Same box as the music peek. */
export function AiPeek({ bandHeight, firstLine, highContrast = false, reduceMotion = false }: AiPeekProps) {
  const primary = highContrast ? "CanvasText" : whiteAlpha(palette.level.textPrimary);
  const secondary = highContrast ? "CanvasText" : whiteAlpha(palette.level.textSecondary);
  const ellipsis: CSSProperties = { overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap", minWidth: 0 };
  return (
    <div
      data-part="ai-peek"
      style={{ boxSizing: "border-box", width: FILL, height: FILL, minWidth: 0, display: "flex", flexDirection: "column", userSelect: "none" }}
    >
      <div style={{ height: bandHeight, flex: "none" }} />
      <div
        style={{
          flex: 1,
          minHeight: 0,
          minWidth: 0,
          boxSizing: "border-box",
          display: "flex",
          alignItems: "center",
          gap: spacing.inline,
          paddingTop: spacing.inline,
          paddingBottom: spacing.islandInset,
          paddingInline: spacing.islandInset,
        }}
      >
        <div style={{ width: layout.metrics.peekArtSize, height: layout.metrics.peekArtSize, flex: "none", display: "grid", placeItems: "center" }}>
          <AiOrb size={symbolSize.prominent} pulse={0} running={false} highContrast={highContrast} reduceMotion={reduceMotion} />
        </div>
        <div style={{ flex: "1 1 0", minWidth: 0, display: "flex", flexDirection: "column", justifyContent: "center", gap: spacing.line }}>
          <div style={{ ...roleStyle("label", primary), ...ellipsis }}>{firstLine}</div>
          <div style={{ ...roleStyle("micro", secondary), ...ellipsis }}>{AI_PEEK_CAPTION}</div>
        </div>
      </div>
    </div>
  );
}
