import { describe, expect, it } from "vitest";
import { firstLine, renderedLength, renderInline } from "./answer-text";
import { ChunkRuns, MAX_CHUNK_RUNS } from "./chunk-runs";

describe("ChunkRuns", () => {
  it("segments a growing answer by rendered length", () => {
    const runs = new ChunkRuns();
    runs.record(5, 1);
    runs.record(9, 2);
    expect(runs.runs.map((r) => [r.start, r.end])).toEqual([
      [0, 5],
      [5, 9],
    ]);
  });

  it("never moves a boundary backwards", () => {
    const runs = new ChunkRuns();
    runs.record(10, 1);
    runs.record(8, 2); // markdown closed and shrank the rendered text
    expect(runs.runs[1]).toMatchObject({ start: 10, end: 10 });
    expect(runs.length).toBe(10);
  });

  it("keeps only the newest 64 runs", () => {
    const runs = new ChunkRuns();
    for (let i = 1; i <= 100; i += 1) runs.record(i, i);
    expect(runs.runs).toHaveLength(MAX_CHUNK_RUNS);
    expect(runs.runs[0]?.index).toBe(36);
  });

  it("a run that arrives after now is not fading in", () => {
    const runs = new ChunkRuns();
    runs.record(4, 10);
    runs.record(8, 10.5);
    expect(runs.live(10.2, 0.4, 8).map((r) => r.index)).toEqual([0]);
    expect(runs.live(9.9, 0.4, 8)).toEqual([]);
  });

  it("drops runs older than the window, clamps to the text, skips empty ones", () => {
    const runs = new ChunkRuns();
    runs.record(4, 0);
    runs.record(10, 1);
    runs.record(10, 1.1);
    const live = runs.live(1.2, 0.5, 7);
    expect(live.map((r) => [r.start, r.end])).toEqual([[4, 7]]);
  });
});

describe("answer text", () => {
  it("interprets inline markdown", () => {
    expect(renderInline("**bold** and *it* and `code` and [a link](https://x.y)")).toBe(
      "bold and it and code and a link",
    );
  });
  it("leaves a half-streamed marker literal", () => {
    expect(renderInline("a **bol")).toBe("a **bol");
    expect(renderedLength("a **bol")).toBe(7);
    expect(renderedLength("a **bol**")).toBe(5);
  });
  it("counts grapheme clusters", () => {
    expect(renderedLength("🇮🇹é")).toBe(2);
  });
  it("first line skips blanks and is capped", () => {
    expect(firstLine("\n  \n**Hi** there\nsecond")).toBe("Hi there");
    expect(firstLine("x".repeat(300))).toHaveLength(140);
  });
});
