// A manual clock and frame scheduler so the animator runs deterministically in tests.
import type { Clock, FrameScheduler } from "./animator";

export class ManualLoop implements Clock, FrameScheduler {
  private time = 0;
  private next = 1;
  private pending = new Map<number, () => void>();

  now(): number {
    return this.time;
  }

  request(callback: () => void): number {
    const handle = this.next;
    this.next += 1;
    this.pending.set(handle, callback);
    return handle;
  }

  cancel(handle: number): void {
    this.pending.delete(handle);
  }

  get queued(): number {
    return this.pending.size;
  }

  /** Moves the clock by `seconds`, then runs the frame callbacks that were waiting. */
  advance(seconds: number): void {
    this.time += seconds;
    const callbacks = [...this.pending.values()];
    this.pending.clear();
    for (const callback of callbacks) callback();
  }
}
