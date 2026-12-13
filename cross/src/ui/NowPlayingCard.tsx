import { useState, type CSSProperties, type KeyboardEvent, type PointerEvent, type ReactNode } from "react";
import { useFrameClock, type NowPlayingController } from "../nowplaying/hooks";
import {
  CARD_ART,
  SCRUB_HIT,
  SCRUB_KEY_STEP,
  SCRUB_TRACK,
  SCRUB_TRACK_ACTIVE,
  TRANSPORT_H,
  TRANSPORT_W,
} from "../nowplaying/constants";
import { elapsedAt, fractionFromX, progressAt, remainingLabel, sourceName, timeLabel } from "../nowplaying/logic";
import { nowPlayingColors, roleStyle, type NowPlayingColors } from "../nowplaying/theme";
import { motion } from "../tokens";
import { NowPlayingArt } from "./NowPlayingArt";
import { NowPlayingMarquee } from "./NowPlayingMarquee";
import { scale, spacing, symbolSize } from "./spacing.provisional";

export interface NowPlayingCardProps {
  controller: NowPlayingController;
  highContrast?: boolean;
  reduceMotion?: boolean;
}

/**
 * The expanded Now Playing card. It fills the column its parent gives it and adds no side inset of
 * its own: the parent owns `panelSide`, so a long title can never push the content out of it.
 * Spacing follows audit row 10: art 64, art to text `group`, title to artist `line`, source `row`
 * above, art row to bar `section`, bar to its labels by the 14 px hit frame, controls `s` below the
 * labels.
 */
export function NowPlayingCard({ controller, highContrast = false, reduceMotion = false }: NowPlayingCardProps) {
  const { state, artSrc, accent } = controller;
  if (state === null) return null;
  const colors = nowPlayingColors(accent, highContrast);
  const source = sourceName(state.appId);
  return (
    <section
      data-part="nowplaying-card"
      aria-label="Now playing"
      style={{
        boxSizing: "border-box",
        width: "100%",
        minWidth: 0,
        display: "flex",
        flexDirection: "column",
        gap: spacing.section,
        userSelect: "none",
      }}
    >
      <div style={{ display: "flex", alignItems: "center", gap: spacing.group, minWidth: 0 }}>
        <NowPlayingArt src={artSrc} size={CARD_ART} colors={colors} glow />
        <div
          style={{
            flex: "1 1 0",
            minWidth: 0,
            display: "flex",
            flexDirection: "column",
            gap: spacing.line,
          }}
        >
          {state.title !== "" ? (
            <NowPlayingMarquee text={state.title} style={roleStyle("title", colors.primary)} reduceMotion={reduceMotion} />
          ) : null}
          {state.artist !== "" ? (
            <NowPlayingMarquee text={state.artist} style={roleStyle("callout", colors.secondary)} reduceMotion={reduceMotion} />
          ) : null}
          {source !== "" ? (
            <div
              style={{
                ...roleStyle("micro", colors.tertiary),
                marginTop: spacing.row - spacing.line,
                minWidth: 0,
                overflow: "hidden",
                textOverflow: "ellipsis",
                whiteSpace: "nowrap",
              }}
            >
              {source}
            </div>
          ) : null}
        </div>
      </div>
      <Scrubber controller={controller} colors={colors} reduceMotion={reduceMotion} />
      <Transport controller={controller} colors={colors} reduceMotion={reduceMotion} />
    </section>
  );
}

function Scrubber({ controller, colors, reduceMotion }: { controller: NowPlayingController; colors: NowPlayingColors; reduceMotion: boolean }) {
  const { state } = controller;
  const [drag, setDrag] = useState<number | null>(null);
  const [hover, setHover] = useState(false);
  const now = useFrameClock((state?.playing ?? false) || drag !== null);
  if (state === null) return null;

  const canSeek = state.controls.seek && state.duration > 0;
  const fraction = drag ?? progressAt(state, now);
  const elapsed = drag === null ? elapsedAt(state, now) : drag * state.duration;
  const active = hover || drag !== null;

  const at = (event: PointerEvent<HTMLDivElement>): number => {
    const rect = event.currentTarget.getBoundingClientRect();
    return fractionFromX(event.clientX - rect.left, rect.width);
  };
  const onKey = (event: KeyboardEvent<HTMLDivElement>) => {
    if (!canSeek) return;
    const step = event.key === "ArrowRight" ? SCRUB_KEY_STEP : event.key === "ArrowLeft" ? -SCRUB_KEY_STEP : 0;
    if (step === 0) return;
    event.preventDefault();
    controller.seekFraction(Math.min(1, Math.max(0, fraction + step)));
  };
  const handlers = canSeek
    ? {
        onPointerDown: (event: PointerEvent<HTMLDivElement>) => {
          event.currentTarget.setPointerCapture(event.pointerId);
          setDrag(at(event));
        },
        onPointerMove: (event: PointerEvent<HTMLDivElement>) => {
          if (drag !== null) setDrag(at(event));
        },
        onPointerUp: (event: PointerEvent<HTMLDivElement>) => {
          if (drag === null) return;
          controller.seekFraction(at(event));
          setDrag(null);
        },
        onPointerCancel: () => setDrag(null),
        onKeyDown: onKey,
      }
    : {};

  const trackHeight = active ? SCRUB_TRACK_ACTIVE : SCRUB_TRACK;
  const transition = reduceMotion ? undefined : `height ${motion.tuning.microDuration}s`;
  return (
    <div style={{ minWidth: 0 }}>
      <div
        role="slider"
        tabIndex={canSeek ? 0 : -1}
        aria-label="Position"
        aria-disabled={!canSeek}
        aria-valuemin={0}
        aria-valuemax={state.duration}
        aria-valuenow={elapsed}
        aria-valuetext={timeLabel(elapsed)}
        {...handlers}
        onPointerEnter={() => setHover(true)}
        onPointerLeave={() => setHover(false)}
        style={{
          height: SCRUB_HIT,
          display: "flex",
          alignItems: "center",
          cursor: canSeek ? "pointer" : "default",
          touchAction: "none",
        }}
      >
        <div style={{ width: "100%", height: trackHeight, borderRadius: trackHeight, background: colors.track, overflow: "hidden", transition }}>
          <div style={{ width: `${fraction * 100}%`, height: "100%", background: colors.accent }} />
        </div>
      </div>
      <div style={{ display: "flex", justifyContent: "space-between", gap: spacing.inline, ...roleStyle("micro", colors.secondary) }}>
        <span>{timeLabel(elapsed)}</span>
        <span>{remainingLabel(state.duration, elapsed)}</span>
      </div>
    </div>
  );
}

const ICONS = {
  previous: "M6 6h2v12H6zM9.5 12 18 18V6z",
  next: "M16 6h2v12h-2zM6 18l8.5-6L6 6z",
  play: "M8 5v14l11-7z",
  pause: "M7 5h3.5v14H7zM13.5 5H17v14h-3.5z",
} as const;

function Transport({ controller, colors, reduceMotion }: { controller: NowPlayingController; colors: NowPlayingColors; reduceMotion: boolean }) {
  const { state } = controller;
  if (state === null) return null;
  return (
    <div
      style={{
        display: "flex",
        justifyContent: "center",
        gap: scale.xl,
        // Label baseline to the transport frame is `s`; the section gap above already adds `section`.
        marginTop: spacing.header - spacing.section,
      }}
    >
      <TransportButton
        label="Previous"
        path={ICONS.previous}
        size={symbolSize.prominent}
        enabled={state.controls.previous}
        onPress={controller.previous}
        colors={colors}
        reduceMotion={reduceMotion}
      />
      <TransportButton
        label={state.playing ? "Pause" : "Play"}
        path={state.playing ? ICONS.pause : ICONS.play}
        size={symbolSize.primary}
        enabled={state.controls.playPause}
        onPress={controller.playPause}
        colors={colors}
        reduceMotion={reduceMotion}
      />
      <TransportButton
        label="Next"
        path={ICONS.next}
        size={symbolSize.prominent}
        enabled={state.controls.next}
        onPress={controller.next}
        colors={colors}
        reduceMotion={reduceMotion}
      />
    </div>
  );
}

interface TransportButtonProps {
  label: string;
  path: string;
  size: number;
  enabled: boolean;
  onPress: () => void;
  colors: NowPlayingColors;
  reduceMotion: boolean;
}

function TransportButton({ label, path, size, enabled, onPress, colors, reduceMotion }: TransportButtonProps): ReactNode {
  const [pressed, setPressed] = useState(false);
  const style: CSSProperties = {
    width: TRANSPORT_W,
    height: TRANSPORT_H,
    padding: 0,
    border: "none",
    background: "none",
    display: "grid",
    placeItems: "center",
    color: enabled ? colors.primary : colors.tertiary,
    cursor: enabled ? "pointer" : "default",
    transform: pressed && !reduceMotion ? `scale(${motion.tuning.pressScale})` : undefined,
    transition: reduceMotion ? undefined : `transform ${motion.tuning.microDuration}s`,
  };
  return (
    <button
      type="button"
      aria-label={label}
      disabled={!enabled}
      onClick={onPress}
      onPointerDown={() => setPressed(true)}
      onPointerUp={() => setPressed(false)}
      onPointerLeave={() => setPressed(false)}
      style={style}
    >
      <svg viewBox="0 0 24 24" width={size} height={size} fill="currentColor" aria-hidden="true">
        <path d={path} />
      </svg>
    </button>
  );
}
