import type { Clock } from "./clock";

interface Entry {
  due: number;
  action: () => void;
  cancelled: boolean;
  fired: boolean;
}

/** Deterministic clock for tests: time moves only through `advance`. */
export class FakeClock implements Clock {
  now = 0;
  private entries: Entry[] = [];

  after(seconds: number, action: () => void): () => void {
    const entry: Entry = { due: this.now + seconds, action, cancelled: false, fired: false };
    this.entries.push(entry);
    return () => {
      entry.cancelled = true;
    };
  }

  /** Timers still waiting to fire. */
  get live(): number {
    return this.entries.filter((e) => !e.cancelled && !e.fired).length;
  }

  advance(seconds: number): void {
    const target = this.now + seconds;
    for (;;) {
      const next = this.entries
        .filter((e) => !e.cancelled && !e.fired && e.due <= target)
        .sort((a, b) => a.due - b.due)[0];
      if (!next) break;
      this.now = next.due;
      next.fired = true;
      next.action();
    }
    this.now = target;
  }
}
