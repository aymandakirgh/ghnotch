import { describe, expect, it } from "vitest";
import fixture from "../../fixtures/machine.json";
import { standardDurations, transition } from "./machine";
import { eventFromFixture, stateFromFixture } from "./fixture";
import { COLLAPSED, EXPANDED, activity, peek, type NotchEvent, type NotchState } from "./types";

describe("machine against the Swift oracle", () => {
  it("covers the whole grid", () => {
    expect(fixture.cases.length).toBe(560);
  });

  it("standard durations equal the oracle's", () => {
    expect(standardDurations).toEqual(fixture.durations);
  });

  it("matches every case of machine.json", () => {
    let checked = 0;
    for (const c of fixture.cases) {
      const result = transition(stateFromFixture(c.state), eventFromFixture(c.event), {
        pinned: c.pinned,
        resting: c.resting,
        durations: fixture.durations,
      });
      const label = JSON.stringify(c);
      expect({ label, next: result.next }).toEqual({ label, next: stateFromFixture(c.next) });
      expect({ label, after: result.autoDismissAfter }).toEqual({ label, after: c.autoDismissAfter });
      checked += 1;
    }
    expect(checked).toBe(fixture.cases.length);
  });
});

// The remaining tests mirror NotchStateMachineTests / NowPlayingStateMachinePriorityTests, with
// Swift's `music` as the resting activity.
const music = "nowplaying";
const rest = activity(music);
const trackPeek = { id: "nowplaying:t", duration: 3 };
const next = (state: NotchState, event: NotchEvent, pinned = false, resting: string | null = music) =>
  transition(state, event, { pinned, resting });
const post = (id: string, duration: number | null = null): NotchEvent => ({ kind: "peekPosted", id, duration });

describe("priority with a resting activity", () => {
  it("never times out the resting activity", () => {
    expect(next(COLLAPSED, { kind: "activityPosted", id: music }).autoDismissAfter).toBeNull();
    expect(next(rest, { kind: "timeout", transient: "activity" }).next).toEqual(rest);
  });

  it("other activities time out back to the music", () => {
    const posted = next(rest, { kind: "activityPosted", id: "timer" });
    expect(posted.next).toEqual(activity("timer"));
    expect(posted.autoDismissAfter).toBe(standardDurations.activity);
    expect(next(activity("timer"), { kind: "timeout", transient: "activity" }).next).toEqual(rest);
  });

  it("plays a peek over the resting activity for its own duration", () => {
    const result = next(rest, post(trackPeek.id, trackPeek.duration));
    expect(result.next).toEqual(peek(trackPeek.id, trackPeek.duration));
    expect(result.autoDismissAfter).toBe(trackPeek.duration);
  });

  it("does not interrupt an unrelated activity or a non-resting one", () => {
    expect(next(activity("timer"), post("p")).next).toEqual(activity("timer"));
    expect(next(rest, post("p"), false, null).next).toEqual(rest);
  });

  it("returns to the music, not collapsed, after a peek", () => {
    expect(next(peek("p"), { kind: "timeout", transient: "peek" }).next).toEqual(rest);
    expect(next(peek("p"), { kind: "timeout", transient: "peek" }, false, null).next).toEqual(COLLAPSED);
  });

  it("lets a hud outrank music and return to it", () => {
    expect(next(rest, { kind: "hudEvent", hud: "volume" }).next).toEqual({ kind: "hud", hud: "volume" });
    expect(next({ kind: "hud", hud: "volume" }, { kind: "timeout", transient: "hud" }).next).toEqual(rest);
    expect(next({ kind: "hud", hud: "volume" }, { kind: "activityPosted", id: music }).next).toEqual({
      kind: "hud",
      hud: "volume",
    });
  });

  it("keeps expanded above music and closes onto it", () => {
    expect(next(EXPANDED, { kind: "activityPosted", id: music }).next).toEqual(EXPANDED);
    for (const kind of ["escape", "hoverExit", "clickAway"] as const) {
      expect(next(EXPANDED, { kind }).next).toEqual(rest);
    }
    expect(next(EXPANDED, { kind: "swipe", direction: "up" }).next).toEqual(rest);
    expect(next(EXPANDED, { kind: "hoverExit" }, true).next).toEqual(EXPANDED);
  });

  it("cannot escape or swipe away the resting activity but can open it", () => {
    expect(next(rest, { kind: "escape" }).next).toEqual(rest);
    expect(next(rest, { kind: "swipe", direction: "up" }).next).toEqual(rest);
    expect(next(rest, { kind: "tap" }).next).toEqual(EXPANDED);
    expect(next(rest, { kind: "hoverEnter" }).next).toEqual(EXPANDED);
  });

  it("collapses when the resting activity itself is dismissed", () => {
    expect(next(rest, { kind: "activityDismissed", id: music }).next).toEqual(COLLAPSED);
  });

  it("behaves as the plain table with no resting activity", () => {
    expect(next(EXPANDED, { kind: "escape" }, false, null).next).toEqual(COLLAPSED);
    expect(next(activity("timer"), { kind: "swipe", direction: "up" }, false, null).next).toEqual(COLLAPSED);
    expect(next(COLLAPSED, post("p"), false, null).autoDismissAfter).toBe(standardDurations.peek);
  });
});

describe("pinning", () => {
  it("suppresses hoverExit, clickAway and an up swipe, but never escape", () => {
    expect(next(EXPANDED, { kind: "hoverExit" }, true, null).next).toEqual(EXPANDED);
    expect(next(EXPANDED, { kind: "clickAway" }, true, null).next).toEqual(EXPANDED);
    expect(next(EXPANDED, { kind: "swipe", direction: "up" }, true, null).next).toEqual(EXPANDED);
    expect(next(EXPANDED, { kind: "escape" }, true, null).next).toEqual(COLLAPSED);
  });
});
