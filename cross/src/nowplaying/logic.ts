// Port of NowPlayingLogic.swift (the pure part) plus the guards the cross-platform payload needs.
// Verified against fixtures/nowplaying.json, which the Swift side produces.
import {
  INT_BITS,
  MAX_TRACK_SECONDS,
  MS_PER_SECOND,
  PAD_WIDTH,
  SECONDS_PER_HOUR,
  SECONDS_PER_MINUTE,
} from "./constants";
import type { ArtSource, Controls, MediaSnapshot, NowPlayingState } from "./types";
import { NO_CONTROLS } from "./types";

// Swift's max/min return the first argument when the second compares false (NaN), which JS Math.max
// does not. The fixture records the difference, so the helpers copy Swift.
const swiftMax = (x: number, y: number): number => (y >= x ? y : x);
const swiftMin = (x: number, y: number): number => (y < x ? y : x);

/** `NowPlayingState.init` clamps elapsed and duration to `>= 0`. */
export const clampNonNegative = (value: number): number => swiftMax(0, value);

export interface Timeline {
  elapsed: number;
  duration: number;
  playing: boolean;
}

/** `elapsed` carried forward by `sinceCapture` seconds while playing, held inside `[0, duration]`. */
export function interpolatedElapsed(state: Timeline, sinceCapture: number): number {
  const advanced = state.playing ? state.elapsed + swiftMax(0, sinceCapture) : state.elapsed;
  const floored = swiftMax(0, advanced);
  return state.duration > 0 ? swiftMin(floored, state.duration) : floored;
}

/** Seeker fraction; 0 when the duration is unknown. */
export function progress(state: Timeline, sinceCapture: number): number {
  if (!(state.duration > 0)) return 0;
  return interpolatedElapsed(state, sinceCapture) / state.duration;
}

/** `m:ss`, or `h:mm:ss` past an hour. Negative and non-finite input reads `0:00`. */
export function timeLabel(seconds: number): string {
  if (!Number.isFinite(seconds) || !(seconds > 0)) return "0:00";
  const total = BigInt(Math.floor(seconds));
  const perMinute = BigInt(SECONDS_PER_MINUTE);
  const s = total % perMinute;
  const m = (total / perMinute) % perMinute;
  const h = total / BigInt(SECONDS_PER_HOUR);
  const pad = (n: bigint): string => n.toString().padStart(PAD_WIDTH, "0");
  if (h > BigInt(0)) return `${BigInt.asIntN(INT_BITS, h)}:${pad(m)}:${pad(s)}`;
  return `${m}:${pad(s)}`;
}

/** Horizontal offset (<= 0) of a ticker with no hold; the fixture's `marqueeOffset`. */
export function marqueeOffset(
  textWidth: number,
  containerWidth: number,
  gap: number,
  speed: number,
  elapsed: number,
): number {
  if (!(containerWidth > 0 && speed > 0 && textWidth > containerWidth)) return 0;
  const period = textWidth + swiftMax(0, gap);
  if (!(period > 0)) return 0;
  const distance = speed * swiftMax(0, elapsed);
  return -(distance % period);
}

// ---------------------------------------------------------------------------------------------
// Guards for the payload. The Rust side already clamps; this is the second line.

/** A finite number above 0, else 0. */
export const finiteOrZero = (value: unknown): number =>
  typeof value === "number" && Number.isFinite(value) && value > 0 ? value : 0;

/** A position or duration: finite, non-negative, and not a live stream's i64::MAX. */
export function sanitizeSeconds(value: unknown): number {
  const v = finiteOrZero(value);
  return v > MAX_TRACK_SECONDS ? 0 : v;
}

const text = (value: unknown): string => (typeof value === "string" ? value : "");

export function sanitizeControls(value: Partial<Controls> | null | undefined): Controls {
  if (!value) return NO_CONTROLS;
  return {
    playPause: value.playPause === true,
    next: value.next === true,
    previous: value.previous === true,
    seek: value.seek === true,
  };
}

const UNIT_SEPARATOR = "\u{1f}";

/** `NowPlayingState.trackIdentity`: null without a title or an artist. */
export function trackIdentity(parts: {
  appId: string | null;
  title: string;
  artist: string;
  album: string;
}): string | null {
  if (parts.title === "" && parts.artist === "") return null;
  return [parts.appId ?? "", parts.title, parts.artist, parts.album].join(UNIT_SEPARATOR);
}

/** Null when nothing is playing or the session has no title and no artist. */
export function sanitize(snapshot: MediaSnapshot | null | undefined): NowPlayingState | null {
  if (!snapshot) return null;
  const title = text(snapshot.title).trim();
  const artist = text(snapshot.artist).trim();
  const album = text(snapshot.album).trim();
  const appId = typeof snapshot.appId === "string" && snapshot.appId !== "" ? snapshot.appId : null;
  const identity = trackIdentity({ appId, title, artist, album });
  if (identity === null) return null;
  const duration = sanitizeSeconds(snapshot.duration);
  const elapsed = sanitizeSeconds(snapshot.elapsed);
  return {
    title,
    artist,
    album,
    appId,
    playing: snapshot.playing === true,
    elapsed: duration > 0 ? Math.min(elapsed, duration) : elapsed,
    duration,
    capturedAtMs: finiteOrZero(snapshot.capturedAtMs),
    controls: sanitizeControls(snapshot.controls),
    artKey: typeof snapshot.artKey === "string" && snapshot.artKey !== "" ? snapshot.artKey : null,
    artUrl: typeof snapshot.artUrl === "string" && snapshot.artUrl !== "" ? snapshot.artUrl : null,
    identity,
  };
}

/** Seconds since the capture; a clock that moved backwards or an absurd gap counts as 0. */
export function sinceCapture(state: Pick<NowPlayingState, "capturedAtMs">, nowMs: number): number {
  if (!Number.isFinite(nowMs) || state.capturedAtMs <= 0) return 0;
  const seconds = (nowMs - state.capturedAtMs) / MS_PER_SECOND;
  return seconds > 0 && seconds <= MAX_TRACK_SECONDS ? seconds : 0;
}

export const elapsedAt = (state: NowPlayingState, nowMs: number): number =>
  interpolatedElapsed(state, sinceCapture(state, nowMs));

/** Progress held to `0...1` for drawing. */
export function progressAt(state: NowPlayingState, nowMs: number): number {
  const p = progress(state, sinceCapture(state, nowMs));
  return Number.isFinite(p) ? Math.min(1, Math.max(0, p)) : 0;
}

/** The right-hand label: `-m:ss`, empty when the length is unknown. */
export function remainingLabel(duration: number, elapsed: number): string {
  if (!(duration > 0)) return "";
  return `-${timeLabel(duration - elapsed)}`;
}

/** Pointer x inside a bar of `width` as a fraction `0...1`. */
export function fractionFromX(x: number, width: number): number {
  if (!(width > 0) || !Number.isFinite(x)) return 0;
  return Math.min(1, Math.max(0, x / width));
}

/** Seconds to seek to, or null when seeking is not allowed or the length is unknown. */
export function seekTarget(state: Pick<NowPlayingState, "duration" | "controls">, fraction: number): number | null {
  if (!state.controls.seek || !(state.duration > 0) || !Number.isFinite(fraction)) return null;
  return Math.min(1, Math.max(0, fraction)) * state.duration;
}

/** Local art always; remote art only with the setting on and an http(s) URL. */
export function artSource(state: Pick<NowPlayingState, "artKey" | "artUrl">, allowRemote: boolean): ArtSource | null {
  if (state.artKey !== null) return { kind: "local", key: state.artKey };
  if (allowRemote && state.artUrl !== null && /^https?:\/\//i.test(state.artUrl)) {
    return { kind: "remote", url: state.artUrl };
  }
  return null;
}

/** A readable name for the owning app: `Spotify.exe` is `Spotify`, an AUMID reads after its `!`. */
export function sourceName(appId: string | null): string {
  if (appId === null) return "";
  const trimmed = appId.trim();
  const parts = (trimmed.split("!").at(-1) ?? trimmed).split(/[.\\/]/).filter((part) => part !== "");
  const last = parts.at(-1) ?? "";
  const body = /^(exe|app|desktop)$/i.test(last) ? (parts.at(-2) ?? last) : last;
  return body === "" ? trimmed : body.charAt(0).toUpperCase() + body.slice(1);
}
