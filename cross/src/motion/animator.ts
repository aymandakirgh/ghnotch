// Drives a vector of numbers on one spring (or, under Reduce Motion, the eased fallback the Mac
// uses). A retarget in flight keeps position and velocity, like SwiftUI. The clock and the frame
// scheduler are injectable so tests run on a fake clock; the default is rAF while moving.
import { motion, type MotionRoleName } from "../tokens";
import { easeOut } from "./easing";
import { sampleSpring, springForRole, type SpringSpec } from "./spring";

export interface Clock {
  /** Seconds, monotonic. */
  now(): number;
}

export interface FrameScheduler {
  request(callback: () => void): number;
  cancel(handle: number): void;
}

export interface AnimateOptions {
  /** Seconds to hold before the spring is released (the content delay). */
  delay?: number;
  /** Overrides the animator-level Reduce Motion for this move. */
  reduceMotion?: boolean;
}

export interface AnimatorOptions {
  clock?: Clock;
  scheduler?: FrameScheduler;
  /** Read at every animateTo. */
  reduceMotion?: () => boolean;
  onFrame?: (value: readonly number[]) => void;
  onSettle?: (value: readonly number[]) => void;
}

type Segment =
  | { kind: "spring"; spec: SpringSpec; offsets: number[]; velocities: number[] }
  | { kind: "ease"; from: number[]; duration: number };

const rafClock: Clock = { now: () => performance.now() / 1000 };

const rafScheduler: FrameScheduler = {
  request: (callback) => requestAnimationFrame(() => callback()),
  cancel: (handle) => cancelAnimationFrame(handle),
};

export const prefersReducedMotion = (): boolean =>
  typeof matchMedia === "function" && matchMedia("(prefers-reduced-motion: reduce)").matches;

export class MotionAnimator {
  private readonly clock: Clock;
  private readonly scheduler: FrameScheduler;
  private readonly options: AnimatorOptions;
  private target: number[];
  private current: number[];
  private rate: number[];
  private segment: Segment | null = null;
  private startedAt = 0;
  private handle: number | null = null;

  constructor(initial: readonly number[], options: AnimatorOptions = {}) {
    this.options = options;
    this.clock = options.clock ?? rafClock;
    this.scheduler = options.scheduler ?? rafScheduler;
    this.target = [...initial];
    this.current = [...initial];
    this.rate = initial.map(() => 0);
  }

  get value(): readonly number[] {
    this.advance();
    return this.current;
  }

  get velocity(): readonly number[] {
    this.advance();
    return this.rate;
  }

  get isMoving(): boolean {
    return this.segment !== null;
  }

  /** Moves to `target` on the spring for `role`, carrying the velocity of any move in flight. */
  animateTo(target: readonly number[], role: MotionRoleName, options: AnimateOptions = {}): void {
    this.advance();
    const reduced = options.reduceMotion ?? this.options.reduceMotion?.() ?? false;
    this.target = [...target];
    this.startedAt = this.clock.now() + (options.delay ?? 0);
    this.segment = reduced
      ? { kind: "ease", from: [...this.current], duration: motion.tuning.reduceMotionDuration }
      : {
          kind: "spring",
          spec: springForRole(role),
          offsets: this.current.map((value, index) => value - (this.target[index] ?? value)),
          velocities: [...this.rate],
        };
    // A reduced move has no velocity to carry; the eased fallback starts from rest.
    if (reduced) this.rate = this.rate.map(() => 0);
    this.schedule();
  }

  /** Jumps to `value` with no animation. */
  set(value: readonly number[]): void {
    this.cancelFrame();
    this.segment = null;
    this.target = [...value];
    this.current = [...value];
    this.rate = value.map(() => 0);
    this.options.onFrame?.(this.current);
  }

  /** Samples the clock once. Called by the frame loop, and directly by tests. */
  tick(): void {
    this.handle = null;
    this.advance();
    this.options.onFrame?.(this.current);
    if (this.segment) this.schedule();
    else this.options.onSettle?.(this.current);
  }

  private schedule(): void {
    if (this.handle === null) this.handle = this.scheduler.request(() => this.tick());
  }

  private cancelFrame(): void {
    if (this.handle !== null) this.scheduler.cancel(this.handle);
    this.handle = null;
  }

  private advance(): void {
    const segment = this.segment;
    if (!segment) return;
    const elapsed = this.clock.now() - this.startedAt;
    if (elapsed <= 0) return;

    if (segment.kind === "ease") {
      const progress = easeOut(elapsed / segment.duration);
      this.current = segment.from.map((from, index) => {
        const to = this.target[index] ?? from;
        return from + (to - from) * progress;
      });
      if (elapsed >= segment.duration) this.finish();
      return;
    }

    let atRest = true;
    // A threshold a tenth of the settle band keeps the last frame invisible and ends the loop.
    const rest = motion.band / 10;
    this.current = this.target.map((to, index) => {
      const sample = sampleSpring(
        segment.spec,
        segment.offsets[index] ?? 0,
        segment.velocities[index] ?? 0,
        elapsed,
      );
      this.rate[index] = sample.velocity;
      if (Math.abs(sample.offset) > rest || Math.abs(sample.velocity) > rest) atRest = false;
      return to + sample.offset;
    });
    if (atRest) this.finish();
  }

  private finish(): void {
    this.current = [...this.target];
    this.rate = this.rate.map(() => 0);
    this.segment = null;
  }
}
