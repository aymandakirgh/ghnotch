// Port of NotchState / NotchEvent / PinReason (gh-notch/Notch). Flat shapes, same as the oracle fixtures.

export type HudKind = "volume" | "brightness" | "keyboardBacklight" | "capsLock" | "charging";
export type TransientKind = "peek" | "hud" | "activity";
export type SwipeDirection = "up" | "down" | "left" | "right";

/** `duration` is seconds or null (null: use the machine's default peek time). */
export interface PeekContent {
  id: string;
  duration: number | null;
}

export type NotchState =
  | { kind: "collapsed" }
  | { kind: "peek"; id: string; duration: number | null }
  | { kind: "activity"; id: string }
  | { kind: "hud"; hud: HudKind }
  | { kind: "expanded" };

export type NotchEvent =
  | { kind: "hoverEnter" }
  | { kind: "hoverExit" }
  | { kind: "tap" }
  | { kind: "swipe"; direction: SwipeDirection }
  | { kind: "escape" }
  | { kind: "clickAway" }
  | { kind: "peekPosted"; id: string; duration: number | null }
  | { kind: "activityPosted"; id: string }
  | { kind: "activityDismissed"; id: string }
  | { kind: "hudEvent"; hud: HudKind }
  | { kind: "timeout"; transient: TransientKind };

export type PinReason = "commandBar" | "permissionDialog" | "shelfDrag";

export interface TransientDurations {
  peek: number;
  hud: number;
  activity: number;
}

export interface NotchTransition {
  next: NotchState;
  /** Seconds. Non-null: (re)start the auto-dismiss timer. Null: leave any timer alone. */
  autoDismissAfter: number | null;
}

export const COLLAPSED: NotchState = { kind: "collapsed" };
export const EXPANDED: NotchState = { kind: "expanded" };

export function statesEqual(a: NotchState, b: NotchState): boolean {
  switch (a.kind) {
    case "collapsed":
    case "expanded":
      return a.kind === b.kind;
    case "peek":
      return b.kind === "peek" && a.id === b.id && a.duration === b.duration;
    case "activity":
      return b.kind === "activity" && a.id === b.id;
    case "hud":
      return b.kind === "hud" && a.hud === b.hud;
  }
}

/** Accepts a fixture-style peek with the duration key missing. */
export function peek(id: string, duration: number | null = null): NotchState {
  return { kind: "peek", id, duration };
}

export function activity(id: string): NotchState {
  return { kind: "activity", id };
}
