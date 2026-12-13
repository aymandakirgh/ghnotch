// Glue between the media payload and the island state machine.
import type { NowPlayingSnapshot } from "../state";
import { sanitize } from "./logic";
import type { MediaEvent, NowPlayingState } from "./types";

/** What `NowPlayingCoordinator.update` takes: none, playing or paused, plus the track identity. */
export function activitySnapshot(state: NowPlayingState | null): NowPlayingSnapshot {
  if (state === null) return { phase: "none", trackIdentity: null };
  return { phase: state.playing ? "playing" : "paused", trackIdentity: state.identity };
}

/** The next UI state for an event. A null player, or a session with no title and artist, is `null`. */
export function reduceEvent(event: MediaEvent | null | undefined): NowPlayingState | null {
  return sanitize(event?.state);
}

/**
 * After a seek the player's own event can lag by a poll; this keeps the bar where the user put it
 * until the next event replaces it.
 */
export function withSeek(state: NowPlayingState, seconds: number, nowMs: number): NowPlayingState {
  return { ...state, elapsed: seconds, capturedAtMs: nowMs };
}
