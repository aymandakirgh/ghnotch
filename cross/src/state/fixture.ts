// Test helper: turns the oracle's JSON shapes into the machine's types. Tests import this; the
// shipped code does not.
import type { HudKind, NotchEvent, NotchState, SwipeDirection, TransientKind } from "./types";

type Raw = Record<string, unknown>;

const str = (raw: Raw, key: string): string => {
  const value = raw[key];
  if (typeof value !== "string") throw new Error(`fixture: ${key} is not a string in ${JSON.stringify(raw)}`);
  return value;
};

const duration = (raw: Raw): number | null => (typeof raw.duration === "number" ? raw.duration : null);

export function stateFromFixture(raw: Raw): NotchState {
  switch (raw.kind) {
    case "collapsed":
    case "expanded":
      return { kind: raw.kind };
    case "peek":
      return { kind: "peek", id: str(raw, "id"), duration: duration(raw) };
    case "activity":
      return { kind: "activity", id: str(raw, "id") };
    case "hud":
      return { kind: "hud", hud: str(raw, "hud") as HudKind };
  }
  throw new Error(`fixture: unknown state ${JSON.stringify(raw)}`);
}

export function eventFromFixture(raw: Raw): NotchEvent {
  switch (raw.kind) {
    case "hoverEnter":
    case "hoverExit":
    case "tap":
    case "escape":
    case "clickAway":
      return { kind: raw.kind };
    case "swipe":
      return { kind: "swipe", direction: str(raw, "direction") as SwipeDirection };
    case "peekPosted":
      return { kind: "peekPosted", id: str(raw, "id"), duration: duration(raw) };
    case "activityPosted":
    case "activityDismissed":
      return { kind: raw.kind, id: str(raw, "id") };
    case "hudEvent":
      return { kind: "hudEvent", hud: str(raw, "hud") as HudKind };
    case "timeout":
      return { kind: "timeout", transient: str(raw, "transient") as TransientKind };
  }
  throw new Error(`fixture: unknown event ${JSON.stringify(raw)}`);
}
