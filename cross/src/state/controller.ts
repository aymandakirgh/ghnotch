// Port of NotchViewModel's non-visual half: it owns the clock the pure machine schedules against,
// the pin set, the resting activity and the AI answer lifecycle. No DOM, no animation.
import { timing } from "../tokens";
import { systemClock, type Clock } from "./clock";
import { DEFAULT_EXPANDED_CONTENT_HEIGHT } from "./constants";
import {
  AI_ACTIVITY_ID,
  aiAnswerPeek,
  aiEffects,
  aiPhase,
  commandBarKeyAction,
  isBusy,
  restingActivity,
  shouldStayOpen,
  type AIActivityEffect,
  type CommandBarKeyAction,
  type CommandBarStatus,
} from "./ai";
import { standardDurations, transition } from "./machine";
import { COLLAPSED, statesEqual, type NotchEvent, type NotchState, type PinReason, type TransientDurations, type TransientKind } from "./types";

export interface ControllerOptions {
  clock?: Clock;
  durations?: TransientDurations;
  /** Seconds of hovering before the island expands. */
  hoverDwell?: number;
  onStateChange?: (state: NotchState) => void;
}

const transientKind = (state: NotchState): TransientKind | null =>
  state.kind === "peek" || state.kind === "hud" || state.kind === "activity" ? state.kind : null;

export class NotchController {
  state: NotchState = COLLAPSED;
  /** Measured height of the expanded content, reported by the view. */
  expandedContentHeight = DEFAULT_EXPANDED_CONTENT_HEIGHT;
  /** Natural width of the longer text line of a row-layout peek, reported by the view. */
  peekTextWidth = 0;

  private readonly clock: Clock;
  private readonly durations: TransientDurations;
  private readonly hoverDwell: number;
  private readonly onStateChange: ((state: NotchState) => void) | undefined;
  private readonly pins = new Set<PinReason>();
  private baseResting: string | null = null;
  private aiRunning = false;
  private aiPeekToken = 0;
  private cancelDismiss: (() => void) | null = null;
  private cancelHover: (() => void) | null = null;
  private lastCommandBar: CommandBarStatus = { phase: "idle", hasInput: false, hasResult: false };

  constructor(options: ControllerOptions = {}) {
    this.clock = options.clock ?? systemClock;
    this.durations = options.durations ?? standardDurations;
    this.hoverDwell = options.hoverDwell ?? timing.hoverDwell;
    this.onStateChange = options.onStateChange;
  }

  get isExpanded(): boolean {
    return this.state.kind === "expanded";
  }

  get pinned(): boolean {
    return this.pins.size > 0;
  }

  get aiActive(): boolean {
    return this.aiRunning;
  }

  /** An answer in flight while there is one, else music while a track is loaded. */
  get resting(): string | null {
    return restingActivity(this.aiRunning, this.baseResting);
  }

  get hasPendingAutoDismiss(): boolean {
    return this.cancelDismiss !== null;
  }

  private get isAtRest(): boolean {
    return this.state.kind === "activity" && this.state.id === this.resting;
  }

  /** Feed one event through the machine and apply its transition and timer. */
  handle(event: NotchEvent): void {
    const result = transition(this.state, event, {
      pinned: this.pinned,
      durations: this.durations,
      resting: this.resting,
    });
    const changed = !statesEqual(result.next, this.state);
    if (changed) this.state = result.next;

    const kind = transientKind(result.next);
    if (kind !== null) {
      if (result.autoDismissAfter !== null) this.scheduleAutoDismiss(kind, result.autoDismissAfter);
      else if (this.isAtRest) this.clearAutoDismiss(); // a peek timer must not outlive its peek
    } else {
      this.clearAutoDismiss();
    }

    // A stale timeout the machine ignores can orphan the clock: the firing timer cleared itself
    // before calling handle, and an ignored post leaves autoDismissAfter null.
    if (event.kind === "timeout") {
      const current = transientKind(this.state);
      if (current !== null && event.transient !== current && !this.isAtRest && !this.hasPendingAutoDismiss) {
        this.scheduleAutoDismiss(current, this.durationFor(current));
      }
    }

    if (changed) this.onStateChange?.(this.state);
  }

  setPin(reason: PinReason, active: boolean): void {
    if (active) this.pins.add(reason);
    else this.pins.delete(reason);
  }

  /** Set or clear the resting activity music wants. Does not move the island: post or dismiss after. */
  setRestingActivity(id: string | null): void {
    this.baseResting = id;
  }

  /** Pointer entered the island: expand after the dwell. Re-entering restarts the dwell. */
  pointerEntered(): void {
    this.clearHover();
    this.cancelHover = this.clock.after(this.hoverDwell, () => {
      this.cancelHover = null;
      this.handle({ kind: "hoverEnter" });
    });
  }

  pointerLeft(): void {
    this.clearHover();
    this.handle({ kind: "hoverExit" });
  }

  /** Apply one effect of the answer's lifecycle. */
  applyAI(effect: AIActivityEffect): void {
    switch (effect) {
      case "activate":
        this.aiRunning = true;
        this.handle({ kind: "activityPosted", id: AI_ACTIVITY_ID });
        break;
      case "complete": {
        this.aiPeekToken += 1;
        const peek = aiAnswerPeek(this.aiPeekToken);
        // Posted while the answer still rests the island, so the peek may play over it.
        this.handle({ kind: "peekPosted", id: peek.id, duration: peek.duration });
        this.aiRunning = false;
        break;
      }
      case "deactivate":
        this.aiRunning = false;
        this.handle({ kind: "activityDismissed", id: AI_ACTIVITY_ID });
        break;
    }
  }

  /**
   * The command bar changed. Sets the pin (none while thinking or streaming) and turns the answer's
   * phase change into the island's activity and peek.
   */
  setCommandBar(status: CommandBarStatus): void {
    const old = this.lastCommandBar;
    this.lastCommandBar = status;
    this.setPin("commandBar", shouldStayOpen(status));
    const hasAnswer = status.hasResult;
    for (const effect of aiEffects(aiPhase(old.phase), aiPhase(status.phase), hasAnswer)) this.applyAI(effect);
  }

  /**
   * Esc in the command bar. While an answer is on its way the caller must stop it (then report the
   * idle phase through setCommandBar) and the panel stays open; otherwise the panel closes.
   */
  pressEscape(): CommandBarKeyAction {
    const action = commandBarKeyAction("escape", isBusy(this.lastCommandBar.phase));
    if (action === "collapse") this.handle({ kind: "escape" });
    return action;
  }

  private durationFor(kind: TransientKind): number {
    return this.durations[kind];
  }

  private scheduleAutoDismiss(kind: TransientKind, seconds: number): void {
    this.clearAutoDismiss();
    const cancel = this.clock.after(seconds, () => {
      this.cancelDismiss = null;
      this.handle({ kind: "timeout", transient: kind });
    });
    this.cancelDismiss = cancel;
  }

  private clearAutoDismiss(): void {
    this.cancelDismiss?.();
    this.cancelDismiss = null;
  }

  private clearHover(): void {
    this.cancelHover?.();
    this.cancelHover = null;
  }
}
