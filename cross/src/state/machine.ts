// Port of NotchStateMachine.swift: a pure transition table. Priority rules:
// hud > activity > peek; expanded outranks every transient; `pinned` suppresses hoverExit and
// clickAway collapse; escape always wins; a resting activity (music, an answer in flight) is where
// every route to "collapsed" lands and never times out; a timeout only dismisses the transient
// kind that started it.
import { timing } from "../tokens";
import {
  COLLAPSED,
  EXPANDED,
  activity,
  statesEqual,
  type NotchEvent,
  type NotchState,
  type NotchTransition,
  type SwipeDirection,
  type TransientDurations,
  type TransientKind,
} from "./types";

export const standardDurations: TransientDurations = { ...timing.transient };

export interface TransitionOptions {
  pinned?: boolean;
  durations?: TransientDurations;
  /** Id of the resting activity, or null. */
  resting?: string | null;
}

const stay = (state: NotchState): NotchTransition => ({ next: state, autoDismissAfter: null });

const restState = (resting: string | null): NotchState => (resting === null ? COLLAPSED : activity(resting));

const settle = (state: NotchState, resting: string | null): NotchTransition => {
  const target = restState(resting);
  return statesEqual(state, target) ? stay(state) : { next: target, autoDismissAfter: null };
};

export function transition(from: NotchState, on: NotchEvent, options: TransitionOptions = {}): NotchTransition {
  const pinned = options.pinned ?? false;
  const durations = options.durations ?? standardDurations;
  const resting = options.resting ?? null;

  switch (on.kind) {
    case "hudEvent":
    case "activityPosted":
    case "peekPosted":
      return forPost(on, from, durations, resting);
    case "activityDismissed":
      return forActivityDismissed(on.id, from, resting);
    case "timeout":
      return forTimeout(on.transient, from, resting);
    case "hoverEnter":
    case "tap":
      return forOpen(on, from);
    case "escape":
    case "hoverExit":
    case "clickAway":
      return forClose(on, from, pinned, resting);
    case "swipe":
      return forSwipe(on.direction, from, pinned, resting);
  }
}

function forPost(
  event: Extract<NotchEvent, { kind: "hudEvent" | "activityPosted" | "peekPosted" }>,
  from: NotchState,
  durations: TransientDurations,
  resting: string | null,
): NotchTransition {
  switch (event.kind) {
    case "hudEvent":
      if (from.kind === "expanded") return stay(from);
      return { next: { kind: "hud", hud: event.hud }, autoDismissAfter: durations.hud };
    case "activityPosted":
      if (from.kind === "expanded" || from.kind === "hud") return stay(from);
      // The resting activity stays up until it is dismissed.
      return {
        next: activity(event.id),
        autoDismissAfter: event.id === resting ? null : durations.activity,
      };
    case "peekPosted": {
      const plays =
        from.kind === "collapsed" ||
        from.kind === "peek" ||
        (from.kind === "activity" && resting !== null && from.id === resting);
      if (!plays) return stay(from);
      return {
        next: { kind: "peek", id: event.id, duration: event.duration },
        autoDismissAfter: event.duration ?? durations.peek,
      };
    }
  }
}

function forActivityDismissed(id: string, from: NotchState, resting: string | null): NotchTransition {
  if (from.kind === "activity" && from.id === id) {
    // Dismissing the resting activity itself leaves nothing to rest on.
    return { next: restState(resting === id ? null : resting), autoDismissAfter: null };
  }
  return stay(from);
}

function forTimeout(kind: TransientKind, from: NotchState, resting: string | null): NotchTransition {
  if (from.kind === "activity" && kind === "activity" && resting !== null && from.id === resting) {
    return stay(from); // the resting activity never times out
  }
  if (from.kind === kind) return { next: restState(resting), autoDismissAfter: null };
  return stay(from); // stale timer: never dismiss a different state
}

function forOpen(event: NotchEvent, from: NotchState): NotchTransition {
  if (event.kind === "hoverEnter") {
    // Hovering a hud must not yank the panel open mid volume-change.
    if (from.kind === "hud" || from.kind === "expanded") return stay(from);
    return { next: EXPANDED, autoDismissAfter: null };
  }
  return from.kind === "expanded" ? stay(from) : { next: EXPANDED, autoDismissAfter: null };
}

function forClose(event: NotchEvent, from: NotchState, pinned: boolean, resting: string | null): NotchTransition {
  if (event.kind === "escape") return settle(from, resting);
  if (from.kind === "expanded" && !pinned) return settle(from, resting);
  return stay(from);
}

function forSwipe(
  direction: SwipeDirection,
  from: NotchState,
  pinned: boolean,
  resting: string | null,
): NotchTransition {
  switch (direction) {
    case "down":
      return from.kind === "expanded" ? stay(from) : { next: EXPANDED, autoDismissAfter: null };
    case "up":
      if (from.kind === "collapsed") return stay(from);
      // A stray swipe while typing must not close the command bar.
      if (from.kind === "expanded" && pinned) return stay(from);
      return settle(from, resting);
    case "left":
    case "right":
      return stay(from); // reserved: track skip / tab switch
  }
}
