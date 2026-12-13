import type { NowPlayingController } from "../nowplaying/hooks";
import { BARS_HEIGHT, WING_TILE } from "../nowplaying/constants";
import { nowPlayingColors } from "../nowplaying/theme";
import { NowPlayingArt } from "./NowPlayingArt";
import { NowPlayingBars } from "./NowPlayingBars";
import { spacing } from "./spacing.provisional";

export interface NowPlayingActivityProps {
  controller: NowPlayingController;
  /** Height of the pill's band; the content is centred in it. */
  height: number;
  highContrast?: boolean;
  reduceMotion?: boolean;
}

/**
 * Music in the collapsed pill: the art thumb on the left, the bars on the right. Both sit
 * `islandInset` from the island side, the same on the left and the right (audit row 8). The middle
 * stays empty for the shell, which draws time and battery elsewhere or a camera notch there.
 */
export function NowPlayingActivity({ controller, height, highContrast = false, reduceMotion = false }: NowPlayingActivityProps) {
  const { state, artSrc, accent } = controller;
  if (state === null) return null;
  const colors = nowPlayingColors(accent, highContrast);
  return (
    <div
      data-part="nowplaying-activity"
      style={{
        boxSizing: "border-box",
        width: "100%",
        minWidth: 0,
        height,
        paddingInline: spacing.islandInset,
        display: "flex",
        alignItems: "center",
        justifyContent: "space-between",
        pointerEvents: "none",
        userSelect: "none",
      }}
    >
      <NowPlayingArt src={artSrc} size={WING_TILE} colors={colors} />
      <NowPlayingBars playing={state.playing} tint={colors.accent} height={BARS_HEIGHT} reduceMotion={reduceMotion} />
    </div>
  );
}
