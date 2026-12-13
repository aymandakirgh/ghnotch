import { useEffect, useState } from "react";
import { ART_GLOW_BLUR, ART_RADIUS_RATIO } from "../nowplaying/constants";
import type { NowPlayingColors } from "../nowplaying/theme";
import { palette } from "../tokens";
import { hairline } from "./spacing.provisional";

export interface NowPlayingArtProps {
  src: string | null;
  size: number;
  colors: NowPlayingColors;
  /** Draw the soft glow in the cover's own colour behind the tile (the card does, the pill does not). */
  glow?: boolean;
}

/** Album art with continuous-looking corners, or a quiet note glyph while there is none. */
export function NowPlayingArt({ src, size, colors, glow = false }: NowPlayingArtProps) {
  const [failed, setFailed] = useState(false);
  useEffect(() => setFailed(false), [src]);
  const radius = size * ART_RADIUS_RATIO;
  const tile = (
    <div
      style={{
        position: "relative",
        width: size,
        height: size,
        flex: "none",
        boxSizing: "border-box",
        overflow: "hidden",
        borderRadius: radius,
        background: colors.tileFill,
        border: `${hairline}px solid ${colors.border}`,
        display: "grid",
        placeItems: "center",
      }}
    >
      {src !== null && !failed ? (
        <img
          src={src}
          alt=""
          draggable={false}
          onError={() => setFailed(true)}
          style={{ position: "absolute", inset: 0, width: "100%", height: "100%", objectFit: "cover" }}
        />
      ) : (
        <svg viewBox="0 0 24 24" width={size / 2} height={size / 2} aria-hidden="true" fill={colors.secondary}>
          <path d="M9 3v11.3A3.5 3.5 0 1 0 11 17.5V8h6V3H9z" />
        </svg>
      )}
    </div>
  );
  if (!glow || colors.glow === null) return tile;
  return (
    <div style={{ position: "relative", width: size, height: size, flex: "none" }}>
      <div
        aria-hidden="true"
        style={{
          position: "absolute",
          inset: 0,
          borderRadius: radius,
          background: colors.glow,
          filter: `blur(${ART_GLOW_BLUR}px)`,
          opacity: palette.level.glow,
        }}
      />
      {tile}
    </div>
  );
}
