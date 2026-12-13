import { describe, expect, it } from "vitest";
import { aiAnswerPeek, commandBarKeyAction, type CommandBarStatus } from "./ai";
import { FakeClock } from "./fake-clock";
import { NotchController } from "./controller";
import { NowPlayingCoordinator } from "./coordinator";
import { pausedRetractDelay, peekDuration, type NowPlayingSnapshot } from "./nowplaying";
import { COLLAPSED, EXPANDED, activity, peek, type NotchState } from "./types";
import { timing } from "../tokens";

const transient = timing.transient;
const music = activity("nowplaying");
const ai = activity("ai");

function rig(hoverDwell?: number) {
  const clock = new FakeClock();
  const changes: NotchState[] = [];
  const controller = new NotchController({
    clock,
    ...(hoverDwell === undefined ? {} : { hoverDwell }),
    onStateChange: (s) => changes.push(s),
  });
  return { clock, controller, changes };
}

const bar = (phase: CommandBarStatus["phase"], hasInput = false, hasResult = false): CommandBarStatus => ({
  phase,
  hasInput,
  hasResult,
});

describe("basics", () => {
  it("starts collapsed; tap expands and escape collapses", () => {
    const { controller } = rig();
    expect(controller.state).toEqual(COLLAPSED);
    controller.handle({ kind: "tap" });
    expect(controller.isExpanded).toBe(true);
    controller.handle({ kind: "escape" });
    expect(controller.state).toEqual(COLLAPSED);
  });

  it("fires the state callback only on real changes", () => {
    const { controller, changes } = rig();
    for (const kind of ["tap", "tap", "hoverEnter", "escape", "escape"] as const) controller.handle({ kind });
    expect(changes).toEqual([EXPANDED, COLLAPSED]);
  });
});

describe("pinning", () => {
  it("blocks hoverExit and clickAway until cleared", () => {
    const { controller } = rig();
    controller.handle({ kind: "tap" });
    controller.setPin("commandBar", true);
    controller.handle({ kind: "hoverExit" });
    controller.handle({ kind: "clickAway" });
    expect(controller.isExpanded).toBe(true);
    controller.setPin("commandBar", false);
    controller.handle({ kind: "hoverExit" });
    expect(controller.state).toEqual(COLLAPSED);
  });

  it("stays pinned while any reason remains", () => {
    const { controller } = rig();
    controller.setPin("commandBar", true);
    controller.setPin("shelfDrag", true);
    controller.setPin("commandBar", false);
    expect(controller.pinned).toBe(true);
    controller.setPin("shelfDrag", false);
    expect(controller.pinned).toBe(false);
  });

  it("collapses on escape even when pinned", () => {
    const { controller } = rig();
    controller.handle({ kind: "tap" });
    controller.setPin("permissionDialog", true);
    controller.handle({ kind: "escape" });
    expect(controller.state).toEqual(COLLAPSED);
  });
});

describe("auto-dismiss clock", () => {
  it("collapses a hud after its duration", () => {
    const { controller, clock } = rig();
    controller.handle({ kind: "hudEvent", hud: "volume" });
    expect(controller.hasPendingAutoDismiss).toBe(true);
    clock.advance(transient.hud - 0.01);
    expect(controller.state.kind).toBe("hud");
    clock.advance(0.02);
    expect(controller.state).toEqual(COLLAPSED);
    expect(controller.hasPendingAutoDismiss).toBe(false);
  });

  it("uses the peek, hud and activity durations", () => {
    for (const [event, duration] of [
      [{ kind: "peekPosted", id: "p", duration: null }, transient.peek],
      [{ kind: "activityPosted", id: "a" }, transient.activity],
    ] as const) {
      const { controller, clock } = rig();
      controller.handle(event);
      clock.advance(duration - 0.01);
      expect(controller.state).not.toEqual(COLLAPSED);
      clock.advance(0.02);
      expect(controller.state).toEqual(COLLAPSED);
    }
  });

  it("cancels the pending dismiss when expanding", () => {
    const { controller, clock } = rig();
    controller.handle({ kind: "hudEvent", hud: "volume" });
    controller.handle({ kind: "tap" });
    expect(controller.hasPendingAutoDismiss).toBe(false);
    clock.advance(transient.hud * 4);
    expect(controller.isExpanded).toBe(true);
  });

  it("restarts the clock when a transient is replaced", () => {
    const { controller, clock } = rig();
    controller.handle({ kind: "hudEvent", hud: "volume" });
    clock.advance(transient.hud * 0.7);
    controller.handle({ kind: "hudEvent", hud: "brightness" });
    clock.advance(transient.hud * 0.7);
    expect(controller.state).toEqual({ kind: "hud", hud: "brightness" });
    clock.advance(transient.hud * 0.5);
    expect(controller.state).toEqual(COLLAPSED);
  });

  it("keeps the resting activity past the activity timeout", () => {
    const { controller, clock } = rig();
    controller.setRestingActivity("nowplaying");
    controller.handle({ kind: "activityPosted", id: "nowplaying" });
    expect(controller.hasPendingAutoDismiss).toBe(false);
    clock.advance(transient.activity * 4);
    expect(controller.state).toEqual(music);
  });

  it("returns to the music after a peek's own duration", () => {
    const { controller, clock } = rig();
    controller.setRestingActivity("nowplaying");
    controller.handle({ kind: "activityPosted", id: "nowplaying" });
    controller.handle({ kind: "peekPosted", id: "nowplaying:t", duration: peekDuration });
    expect(controller.hasPendingAutoDismiss).toBe(true);
    clock.advance(peekDuration - 0.01);
    expect(controller.state).toEqual(peek("nowplaying:t", peekDuration));
    clock.advance(0.02);
    expect(controller.state).toEqual(music);
    expect(controller.hasPendingAutoDismiss).toBe(false);
  });

  it("re-arms the clock when a stale timeout is ignored", () => {
    const { controller } = rig();
    controller.handle({ kind: "hudEvent", hud: "volume" });
    controller.handle({ kind: "timeout", transient: "peek" });
    expect(controller.state.kind).toBe("hud");
    expect(controller.hasPendingAutoDismiss).toBe(true);
  });
});

describe("hover dwell", () => {
  it("expands only after the dwell and cancels when the pointer leaves", () => {
    const { controller, clock } = rig();
    controller.pointerEntered();
    clock.advance(timing.hoverDwell - 0.01);
    expect(controller.state).toEqual(COLLAPSED);
    clock.advance(0.02);
    expect(controller.isExpanded).toBe(true);

    const second = rig();
    second.controller.pointerEntered();
    second.clock.advance(timing.hoverDwell / 2);
    second.controller.pointerLeft();
    second.clock.advance(timing.hoverDwell * 2);
    expect(second.controller.state).toEqual(COLLAPSED);
  });

  it("collapses on pointer leave unless pinned", () => {
    const { controller, clock } = rig();
    controller.pointerEntered();
    clock.advance(timing.hoverDwell);
    controller.setPin("commandBar", true);
    controller.pointerLeft();
    expect(controller.isExpanded).toBe(true);
    controller.setPin("commandBar", false);
    controller.pointerLeft();
    expect(controller.state).toEqual(COLLAPSED);
  });
});

describe("AI answer lifecycle", () => {
  it("rests the island on the answer and collapse lands on it", () => {
    const { controller } = rig();
    controller.handle({ kind: "tap" });
    controller.applyAI("activate"); // posted while expanded: ignored, but it rests the island
    expect(controller.isExpanded).toBe(true);
    expect(controller.resting).toBe("ai");
    controller.handle({ kind: "escape" });
    expect(controller.state).toEqual(ai);
  });

  it("peeks a finished answer, then settles collapsed", () => {
    const { controller, clock } = rig();
    controller.applyAI("activate");
    expect(controller.state).toEqual(ai);
    controller.applyAI("complete");
    const expected = aiAnswerPeek(1);
    expect(controller.state).toEqual(peek(expected.id, expected.duration));
    expect(controller.aiActive).toBe(false);
    clock.advance(expected.duration ?? 0);
    expect(controller.state).toEqual(COLLAPSED);
  });

  it("restarts the peek timer for a second answer", () => {
    const { controller } = rig();
    controller.applyAI("activate");
    controller.applyAI("complete");
    const first = controller.state;
    controller.applyAI("activate");
    controller.applyAI("complete");
    expect(controller.state).not.toEqual(first);
  });

  it("yields music to the answer and gets it back after the peek", () => {
    const { controller } = rig();
    controller.setRestingActivity("nowplaying");
    controller.handle({ kind: "activityPosted", id: "nowplaying" });
    controller.applyAI("activate");
    expect(controller.state).toEqual(ai);
    expect(controller.resting).toBe("ai");
    controller.applyAI("complete");
    expect(controller.state.kind).toBe("peek");
    expect(controller.resting).toBe("nowplaying");
    controller.handle({ kind: "timeout", transient: "peek" });
    expect(controller.state).toEqual(music);
  });

  it("hands the island back to music when the answer is cancelled", () => {
    const { controller } = rig();
    controller.setRestingActivity("nowplaying");
    controller.handle({ kind: "activityPosted", id: "nowplaying" });
    controller.applyAI("activate");
    controller.applyAI("deactivate");
    expect(controller.state).toEqual(music);
  });

  it("collapses on cancel when there is no music", () => {
    const { controller } = rig();
    controller.applyAI("activate");
    controller.applyAI("deactivate");
    expect(controller.state).toEqual(COLLAPSED);
  });

  it("leaves the answer up when music stops mid-answer", () => {
    const { controller } = rig();
    controller.setRestingActivity("nowplaying");
    controller.handle({ kind: "activityPosted", id: "nowplaying" });
    controller.applyAI("activate");
    controller.setRestingActivity(null);
    controller.handle({ kind: "activityDismissed", id: "nowplaying" });
    expect(controller.state).toEqual(ai);
    controller.applyAI("deactivate");
    expect(controller.state).toEqual(COLLAPSED);
  });
});

describe("command bar: pin and Esc", () => {
  it("pins while there is text or a result, but not while thinking or streaming", () => {
    const { controller } = rig();
    controller.setCommandBar(bar("idle", true));
    expect(controller.pinned).toBe(true);
    controller.setCommandBar(bar("thinking", true));
    expect(controller.pinned).toBe(false);
    controller.setCommandBar(bar("streaming", true, true));
    expect(controller.pinned).toBe(false);
    controller.setCommandBar(bar("done", true, true));
    expect(controller.pinned).toBe(true);
    controller.setCommandBar(bar("idle"));
    expect(controller.pinned).toBe(false);
  });

  it("walks the island through thinking, streaming and the answer peek", () => {
    const { controller } = rig();
    controller.handle({ kind: "tap" });
    controller.setCommandBar(bar("thinking", true));
    expect(controller.aiActive).toBe(true);
    controller.setCommandBar(bar("streaming", true, true)); // one running answer: nothing changes
    controller.handle({ kind: "hoverExit" }); // not pinned while streaming: the panel closes onto the orb
    expect(controller.state).toEqual(ai);
    controller.setCommandBar(bar("done", true, true));
    expect(controller.state.kind).toBe("peek");
    expect(controller.aiActive).toBe(false);
  });

  it("deactivates without a peek when the answer is empty or fails", () => {
    for (const end of [bar("done", true, false), bar("error", true), bar("idle", true)]) {
      const { controller } = rig();
      controller.setCommandBar(bar("thinking", true));
      controller.setCommandBar(end);
      expect(controller.state).toEqual(COLLAPSED);
    }
  });

  it("stops the answer first on Esc, then closes the panel", () => {
    const { controller } = rig();
    controller.handle({ kind: "tap" });
    controller.setCommandBar(bar("streaming", true, true));
    expect(controller.pressEscape()).toBe("cancelStream");
    expect(controller.isExpanded).toBe(true);
    controller.setCommandBar(bar("idle", true));
    expect(controller.pressEscape()).toBe("collapse");
    expect(controller.state).toEqual(COLLAPSED);
  });

  it("maps keys like CommandBarKeyLogic", () => {
    for (const busy of [false, true]) {
      expect(commandBarKeyAction("up", busy)).toBe("historyPrevious");
      expect(commandBarKeyAction("down", busy)).toBe("historyNext");
    }
    expect(commandBarKeyAction("escape", true)).toBe("cancelStream");
    expect(commandBarKeyAction("escape", false)).toBe("collapse");
  });
});

describe("music coordinator", () => {
  const snap = (phase: NowPlayingSnapshot["phase"], trackIdentity = "a"): NowPlayingSnapshot => ({
    phase,
    trackIdentity: phase === "none" ? null : trackIdentity,
  });
  function music_rig() {
    const clock = new FakeClock();
    const controller = new NotchController({ clock });
    const coordinator = new NowPlayingCoordinator(clock, () => [controller]);
    return { clock, controller, coordinator };
  }

  it("widens on the first track without a peek, peeks on a change, drops on stop", () => {
    const { controller, coordinator, clock } = music_rig();
    coordinator.update(snap("playing", "a"));
    expect(controller.state).toEqual(music);
    coordinator.update(snap("playing", "b"));
    expect(controller.state.kind).toBe("peek");
    clock.advance(peekDuration);
    expect(controller.state).toEqual(music);
    coordinator.update(snap("none"));
    expect(controller.state).toEqual(COLLAPSED);
    expect(controller.resting).toBeNull();
  });

  it("drops a track-change peek together with the music it announced", () => {
    const { controller, coordinator } = music_rig();
    coordinator.update(snap("playing", "a"));
    coordinator.update(snap("playing", "b"));
    coordinator.update(snap("none"));
    expect(controller.state).toEqual(COLLAPSED);
  });

  it("retracts a paused session after the delay and resume widens again", () => {
    const { controller, coordinator, clock } = music_rig();
    coordinator.update(snap("playing"));
    expect(clock.live).toBe(0);
    coordinator.update(snap("paused"));
    expect(clock.live).toBe(1);
    clock.advance(pausedRetractDelay - 0.01);
    expect(controller.state).toEqual(music);
    clock.advance(0.02);
    expect(controller.state).toEqual(COLLAPSED);
    expect(controller.resting).toBeNull();

    coordinator.update(snap("paused")); // a repeat of the paused state does not bring it back
    expect(controller.state).toEqual(COLLAPSED);
    coordinator.update(snap("playing"));
    expect(controller.state).toEqual(music);
    expect(controller.resting).toBe("nowplaying");
  });

  it("cancels the timer on resume before the delay", () => {
    const { controller, coordinator, clock } = music_rig();
    coordinator.update(snap("paused"));
    coordinator.update(snap("playing"));
    expect(clock.live).toBe(0);
    clock.advance(pausedRetractDelay * 2);
    expect(controller.state).toEqual(music);
  });

  it("brings the island back on a new track while retracted and gives it its own delay", () => {
    const { controller, coordinator, clock } = music_rig();
    coordinator.update(snap("paused", "a"));
    clock.advance(pausedRetractDelay);
    expect(controller.state).toEqual(COLLAPSED);
    coordinator.update(snap("paused", "b"));
    expect(controller.state).toEqual(music);
    expect(clock.live).toBe(1);
  });

  it("stays retracted through a resync", () => {
    const { controller, coordinator, clock } = music_rig();
    coordinator.update(snap("paused"));
    clock.advance(pausedRetractDelay);
    coordinator.resync();
    expect(controller.state).toEqual(COLLAPSED);
    expect(controller.resting).toBeNull();
  });

  it("does not peek or take the island while an answer runs", () => {
    const { controller, coordinator } = music_rig();
    coordinator.update(snap("playing", "a"));
    controller.applyAI("activate");
    coordinator.update(snap("playing", "b"));
    expect(controller.state).toEqual(ai);
  });
});
