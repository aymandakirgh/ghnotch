import { useEffect, useRef } from "react";
import { BAR_COUNT, BAR_REDUCED_LEVELS, BAR_WIDTH, MS_PER_SECOND } from "../nowplaying/constants";
import { barsSettled, stepBars } from "../nowplaying/visualizer";
import { spacing } from "./spacing.provisional";

export interface NowPlayingBarsProps {
  playing: boolean;
  tint: string;
  height: number;
  reduceMotion?: boolean;
}

/**
 * Decorative equalizer bars. They are not audio-reactive: nothing here listens to audio. They move
 * while something plays and settle when it stops, so the label says as much.
 */
export function NowPlayingBars({ playing, tint, height, reduceMotion = false }: NowPlayingBarsProps) {
  const bars = useRef<(HTMLDivElement | null)[]>([]);
  const heights = useRef<number[]>(Array.from({ length: BAR_COUNT }, () => 0));

  useEffect(() => {
    const paint = (levels: number[]) => {
      levels.forEach((level, i) => {
        const node = bars.current[i];
        if (node) node.style.transform = `scaleY(${Math.max(level, 0)})`;
      });
    };
    if (reduceMotion) {
      heights.current = playing ? [...BAR_REDUCED_LEVELS] : heights.current.map(() => 0);
      paint(heights.current);
      return;
    }
    let raf = 0;
    const frame = (now: number) => {
      heights.current = stepBars(heights.current, BAR_COUNT, now / MS_PER_SECOND, playing);
      paint(heights.current);
      if (playing || !barsSettled(heights.current)) raf = requestAnimationFrame(frame);
    };
    raf = requestAnimationFrame(frame);
    return () => cancelAnimationFrame(raf);
  }, [playing, reduceMotion]);

  return (
    <div
      aria-hidden="true"
      style={{ display: "flex", alignItems: "flex-end", gap: spacing.line, height, flex: "none" }}
    >
      {Array.from({ length: BAR_COUNT }, (_, i) => (
        <div
          key={i}
          ref={(node) => {
            bars.current[i] = node;
          }}
          style={{
            width: BAR_WIDTH,
            height: "100%",
            borderRadius: BAR_WIDTH,
            background: tint,
            transformOrigin: "bottom",
            transform: "scaleY(0)",
          }}
        />
      ))}
    </div>
  );
}
