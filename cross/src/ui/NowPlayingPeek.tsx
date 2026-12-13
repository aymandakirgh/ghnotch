import type { NowPlayingController } from "../nowplaying/hooks";
import { nowPlayingColors, roleStyle } from "../nowplaying/theme";
import { layout } from "../tokens";
import { NowPlayingArt } from "./NowPlayingArt";
import { NowPlayingMarquee } from "./NowPlayingMarquee";
import { spacing } from "./spacing.provisional";

export interface NowPlayingPeekProps {
  controller: NowPlayingController;
  /** Height of the notch band above the row; it stays empty. */
  bandHeight: number;
  highContrast?: boolean;
  reduceMotion?: boolean;
}

/**
 * The track-change peek: art tile, then title over artist, each a marquee when it does not fit.
 * Audit row 9: band bottom to art `s`, art to island bottom and to the sides `islandInset`, art to
 * text `inline`, lines `line` apart, the text block centred on the art, no empty second line.
 */
export function NowPlayingPeek({ controller, bandHeight, highContrast = false, reduceMotion = false }: NowPlayingPeekProps) {
  const { state, artSrc, accent } = controller;
  if (state === null) return null;
  const colors = nowPlayingColors(accent, highContrast);
  return (
    <div
      data-part="nowplaying-peek"
      style={{
        boxSizing: "border-box",
        width: "100%",
        height: "100%",
        minWidth: 0,
        display: "flex",
        flexDirection: "column",
        userSelect: "none",
      }}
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
        <NowPlayingArt src={artSrc} size={layout.metrics.peekArtSize} colors={colors} />
        <div
          style={{
            flex: "1 1 0",
            minWidth: 0,
            display: "flex",
            flexDirection: "column",
            justifyContent: "center",
            gap: spacing.line,
          }}
        >
          {state.title !== "" ? (
            <NowPlayingMarquee text={state.title} style={roleStyle("label", colors.primary)} reduceMotion={reduceMotion} />
          ) : null}
          {state.artist !== "" ? (
            <NowPlayingMarquee text={state.artist} style={roleStyle("micro", colors.secondary)} reduceMotion={reduceMotion} />
          ) : null}
        </div>
      </div>
    </div>
  );
}
