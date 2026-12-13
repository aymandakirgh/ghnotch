// Port of AnswerChunkRuns.swift: where each streamed chunk landed in the rendered text, so the
// view fades one layer per recent chunk instead of one element per character.

export interface ChunkRun {
  index: number;
  /** Half-open range of rendered characters (grapheme clusters). */
  start: number;
  end: number;
  /** Seconds, on the same clock the caller passes to `live`. */
  arrival: number;
}

/** Older runs faded long ago, so the list stays small. */
export const MAX_CHUNK_RUNS = 64;

export class ChunkRuns {
  private list: ChunkRun[] = [];
  private total = 0;
  private nextIndex = 0;

  get runs(): readonly ChunkRun[] {
    return this.list;
  }

  get length(): number {
    return this.total;
  }

  /** A boundary never moves backwards: markdown can shrink the rendered text. */
  record(renderedLength: number, time: number): void {
    const end = Math.max(renderedLength, this.total);
    this.list.push({ index: this.nextIndex, start: this.total, end, arrival: time });
    this.nextIndex += 1;
    this.total = end;
    if (this.list.length > MAX_CHUNK_RUNS) this.list.splice(0, this.list.length - MAX_CHUNK_RUNS);
  }

  /**
   * Runs that arrived less than `window` seconds before `now`, clamped to a text of `total`
   * characters, without the ones that ended up empty. A run that arrives after `now` is not
   * visible yet, so it is not fading in either (the Mac drew it before this check).
   */
  live(now: number, window: number, total: number): ChunkRun[] {
    const out: ChunkRun[] = [];
    for (const run of this.list) {
      const age = now - run.arrival;
      if (!(age >= 0 && age < window)) continue;
      const start = Math.min(run.start, total);
      const end = Math.min(run.end, total);
      if (end > start) out.push({ ...run, start, end });
    }
    return out;
  }
}
