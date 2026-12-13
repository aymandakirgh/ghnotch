// Port of NowPlayingActivityCoordinator: turns now-playing snapshots into island events, including
// the 20 s paused retract. The caller feeds snapshots; time comes from the injected clock.
import type { Clock } from "./clock";
import type { NotchController } from "./controller";
import {
  IDLE_SNAPSHOT,
  isNowPlayingPeek,
  NOW_PLAYING_ACTIVITY_ID,
  effectsAfterIdleRetract,
  nowPlayingEffects,
  nowPlayingPeek,
  pausedRetractDelay,
  pausedTimer,
  type NowPlayingEffect,
  type NowPlayingSnapshot,
} from "./nowplaying";

export class NowPlayingCoordinator {
  private last: NowPlayingSnapshot = IDLE_SNAPSHOT;
  /** The island let go of a paused session; it comes back on resume or a new track. */
  private retractedForIdle = false;
  private cancelPaused: (() => void) | null = null;

  constructor(
    private readonly clock: Clock,
    private readonly controllers: () => NotchController[],
  ) {}

  /** Compare the new snapshot with the last one and apply what changed. */
  update(next: NowPlayingSnapshot): void {
    const old = this.last;
    const effects = this.retractedForIdle ? effectsAfterIdleRetract(old, next) : nowPlayingEffects(old, next);
    this.last = next;
    if (effects.some((e) => e.kind === "activate") || next.phase === "none") this.retractedForIdle = false;
    this.updatePausedTimer(old, next);
    for (const effect of effects) for (const controller of this.controllers()) this.apply(effect, controller);
  }

  /** Bring controllers that were rebuilt (a display change) back in line, without a peek. */
  resync(): void {
    if (this.last.phase === "none" || this.retractedForIdle) return;
    for (const controller of this.controllers()) this.apply({ kind: "activate" }, controller);
  }

  stop(): void {
    this.cancelPaused?.();
    this.cancelPaused = null;
  }

  private updatePausedTimer(old: NowPlayingSnapshot, next: NowPlayingSnapshot): void {
    switch (pausedTimer(old, next)) {
      case "keep":
        return;
      case "cancel":
        this.stop();
        return;
      case "start":
        this.cancelPaused?.();
        this.cancelPaused = null;
        if (this.retractedForIdle) return;
        this.cancelPaused = this.clock.after(pausedRetractDelay, () => this.retractPausedSession());
    }
  }

  private retractPausedSession(): void {
    this.cancelPaused = null;
    if (this.last.phase !== "paused" || this.retractedForIdle) return;
    this.retractedForIdle = true;
    for (const controller of this.controllers()) this.apply({ kind: "deactivate" }, controller);
  }

  private apply(effect: NowPlayingEffect, controller: NotchController): void {
    switch (effect.kind) {
      case "activate":
        controller.setRestingActivity(NOW_PLAYING_ACTIVITY_ID);
        // An answer in flight keeps the island; music returns when it is done.
        if (!controller.aiActive) controller.handle({ kind: "activityPosted", id: NOW_PLAYING_ACTIVITY_ID });
        return;
      case "peek": {
        if (controller.aiActive) return;
        const peek = nowPlayingPeek(effect.trackIdentity);
        controller.handle({ kind: "peekPosted", id: peek.id, duration: peek.duration });
        return;
      }
      case "deactivate": {
        controller.setRestingActivity(null);
        controller.handle({ kind: "activityDismissed", id: NOW_PLAYING_ACTIVITY_ID });
        // A track-change peek must not outlive the music it announced.
        const state = controller.state;
        if (state.kind === "peek" && isNowPlayingPeek(state.id)) {
          controller.handle({ kind: "timeout", transient: "peek" });
        }
      }
    }
  }
}
