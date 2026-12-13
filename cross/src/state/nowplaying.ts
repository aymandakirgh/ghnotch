// Port of NowPlayingActivityLogic.swift and the pure part of NowPlayingActivityCoordinator.
import { timing } from "../tokens";

export type NowPlayingPhase = "none" | "playing" | "paused";

export interface NowPlayingSnapshot {
  phase: NowPlayingPhase;
  trackIdentity: string | null;
}

export type NowPlayingEffect =
  | { kind: "activate" }
  | { kind: "peek"; trackIdentity: string }
  | { kind: "deactivate" };

export type PausedTimer = "start" | "cancel" | "keep";

export const IDLE_SNAPSHOT: NowPlayingSnapshot = { phase: "none", trackIdentity: null };

/** The resting activity music owns while a track is loaded. */
export const NOW_PLAYING_ACTIVITY_ID = "nowplaying";

const NOW_PLAYING_PEEK_PREFIX = "nowplaying:";

export const peekDuration = timing.nowPlaying.peekDuration;
export const pausedRetractDelay = timing.nowPlaying.pausedRetractDelay;

export function nowPlayingPeek(trackIdentity: string): { id: string; duration: number } {
  return { id: NOW_PLAYING_PEEK_PREFIX + trackIdentity, duration: peekDuration };
}

export const isNowPlayingPeek = (id: string): boolean => id.startsWith(NOW_PLAYING_PEEK_PREFIX);

/** The timer runs while paused and restarts when the paused track changes. */
export function pausedTimer(old: NowPlayingSnapshot, next: NowPlayingSnapshot): PausedTimer {
  if (next.phase !== "paused") return old.phase === "paused" ? "cancel" : "keep";
  return old.phase === "paused" && old.trackIdentity === next.trackIdentity ? "keep" : "start";
}

/** After an idle retract only resume or a different track brings the island back. */
export function effectsAfterIdleRetract(old: NowPlayingSnapshot, next: NowPlayingSnapshot): NowPlayingEffect[] {
  if (next.phase === "none") return [];
  if (next.phase === "playing" || next.trackIdentity !== old.trackIdentity) return [{ kind: "activate" }];
  return [];
}

/** The first track after silence widens the island without a peek; a peek follows a track change. */
export function nowPlayingEffects(old: NowPlayingSnapshot, next: NowPlayingSnapshot): NowPlayingEffect[] {
  if (next.phase === "none") return old.phase === "none" ? [] : [{ kind: "deactivate" }];
  if (old.phase === "none") return [{ kind: "activate" }];
  if (next.trackIdentity !== null && next.trackIdentity !== old.trackIdentity) {
    return [{ kind: "peek", trackIdentity: next.trackIdentity }];
  }
  return [];
}
