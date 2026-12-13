import { describe, expect, it } from "vitest";
import { AI_ANSWER_PEEK_SECONDS } from "./constants";
import { aiAnswerPeek, aiEffects, aiPhase, isAIAnswerPeek, restingActivity } from "./ai";
import {
  IDLE_SNAPSHOT,
  effectsAfterIdleRetract,
  isNowPlayingPeek,
  nowPlayingEffects,
  nowPlayingPeek,
  pausedRetractDelay,
  pausedTimer,
  peekDuration,
  type NowPlayingPhase,
  type NowPlayingSnapshot,
} from "./nowplaying";

const snap = (phase: NowPlayingPhase, track = "a"): NowPlayingSnapshot => ({
  phase,
  trackIdentity: phase === "none" ? null : track,
});

describe("now playing logic", () => {
  it("activates on the first track without a peek", () => {
    expect(nowPlayingEffects(IDLE_SNAPSHOT, snap("playing"))).toEqual([{ kind: "activate" }]);
    expect(nowPlayingEffects(IDLE_SNAPSHOT, snap("paused"))).toEqual([{ kind: "activate" }]);
  });

  it("peeks a new track, playing or paused", () => {
    expect(nowPlayingEffects(snap("playing", "a"), snap("playing", "b"))).toEqual([
      { kind: "peek", trackIdentity: "b" },
    ]);
    expect(nowPlayingEffects(snap("paused", "a"), snap("paused", "b"))).toEqual([
      { kind: "peek", trackIdentity: "b" },
    ]);
  });

  it("ignores pause, resume and position changes", () => {
    expect(nowPlayingEffects(snap("playing"), snap("paused"))).toEqual([]);
    expect(nowPlayingEffects(snap("paused"), snap("playing"))).toEqual([]);
    expect(nowPlayingEffects(snap("playing"), snap("playing"))).toEqual([]);
    expect(nowPlayingEffects(IDLE_SNAPSHOT, IDLE_SNAPSHOT)).toEqual([]);
  });

  it("deactivates once on stop", () => {
    expect(nowPlayingEffects(snap("playing"), IDLE_SNAPSHOT)).toEqual([{ kind: "deactivate" }]);
    expect(nowPlayingEffects(snap("paused"), IDLE_SNAPSHOT)).toEqual([{ kind: "deactivate" }]);
  });

  it("times the paused retract", () => {
    expect(pausedTimer(snap("playing"), snap("paused"))).toBe("start");
    expect(pausedTimer(IDLE_SNAPSHOT, snap("paused"))).toBe("start");
    expect(pausedTimer(snap("paused"), snap("paused"))).toBe("keep");
    expect(pausedTimer(snap("paused", "a"), snap("paused", "b"))).toBe("start");
    expect(pausedTimer(snap("paused"), snap("playing"))).toBe("cancel");
    expect(pausedTimer(snap("paused"), IDLE_SNAPSHOT)).toBe("cancel");
    expect(pausedTimer(snap("playing"), snap("playing"))).toBe("keep");
    expect(pausedRetractDelay).toBe(20);
  });

  it("brings the island back after an idle retract only on resume or a new track", () => {
    expect(effectsAfterIdleRetract(snap("paused"), snap("playing"))).toEqual([{ kind: "activate" }]);
    expect(effectsAfterIdleRetract(snap("paused", "a"), snap("paused", "b"))).toEqual([{ kind: "activate" }]);
    expect(effectsAfterIdleRetract(snap("paused"), snap("paused"))).toEqual([]);
    expect(effectsAfterIdleRetract(snap("paused"), IDLE_SNAPSHOT)).toEqual([]);
  });

  it("recognises its peek and carries its duration", () => {
    const peek = nowPlayingPeek("x");
    expect(isNowPlayingPeek(peek.id)).toBe(true);
    expect(peek.duration).toBe(peekDuration);
    expect(peekDuration).toBe(3);
    expect(isNowPlayingPeek("demo")).toBe(false);
    expect(nowPlayingPeek("y").id).not.toBe(peek.id);
  });
});

describe("AI activity logic", () => {
  it("maps stream phases", () => {
    expect(aiPhase("idle")).toBe("idle");
    expect(aiPhase("thinking")).toBe("running");
    expect(aiPhase("streaming")).toBe("running");
    expect(aiPhase("done")).toBe("finished");
    expect(aiPhase("error")).toBe("failed");
  });

  it("activates on start; thinking to streaming changes nothing", () => {
    for (const old of ["idle", "finished", "failed"] as const) expect(aiEffects(old, "running", false)).toEqual(["activate"]);
    expect(aiEffects("running", "running", false)).toEqual([]);
  });

  it("peeks only when there is an answer", () => {
    expect(aiEffects("running", "finished", true)).toEqual(["complete"]);
    expect(aiEffects("running", "finished", false)).toEqual(["deactivate"]);
  });

  it("deactivates on cancel and failure", () => {
    expect(aiEffects("running", "idle", false)).toEqual(["deactivate"]);
    expect(aiEffects("running", "failed", false)).toEqual(["deactivate"]);
    expect(aiEffects("idle", "idle", false)).toEqual([]);
    expect(aiEffects("finished", "idle", true)).toEqual([]);
  });

  it("ranks an answer in flight over music", () => {
    expect(restingActivity(true, "nowplaying")).toBe("ai");
    expect(restingActivity(true, null)).toBe("ai");
    expect(restingActivity(false, "nowplaying")).toBe("nowplaying");
    expect(restingActivity(false, null)).toBeNull();
  });

  it("identifies the answer peek and keys each one", () => {
    const peek = aiAnswerPeek(3);
    expect(isAIAnswerPeek(peek.id)).toBe(true);
    expect(isNowPlayingPeek(peek.id)).toBe(false);
    expect(peek.duration).toBe(AI_ANSWER_PEEK_SECONDS);
    expect(aiAnswerPeek(4).id).not.toBe(peek.id);
  });
});
