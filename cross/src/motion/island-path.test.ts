import { describe, expect, it } from "vitest";
import swift from "./swift-paths.json";
import { geometryFor } from "./island-geometry";
import { islandClipPath, islandPath } from "./island-path";
import { IslandMotion } from "./island";
import { ManualLoop } from "./fake-clock";
import { geometryToVector, vectorToGeometry } from "./island-geometry";
import { layout } from "../tokens";

const TOLERANCE = 0.01;

const numbers = (path: string): number[] => path.match(/-?\d+(?:\.\d+)?(?:e-?\d+)?/gi)?.map(Number) ?? [];
const commands = (path: string): string => path.replace(/[^MLCZ]/g, "");

describe("island path against IslandShape.swift", () => {
  for (const [name, entry] of Object.entries(swift.cases)) {
    it(`${name}: same commands and coordinates as the Swift path`, () => {
      const ours = islandPath(entry.geometry, entry.bounds);
      expect(commands(ours)).toBe(commands(entry.path));
      const a = numbers(ours);
      const b = numbers(entry.path);
      expect(a.length).toBe(b.length);
      a.forEach((value, index) => expect(Math.abs(value - (b[index] ?? NaN))).toBeLessThanOrEqual(TOLERANCE));
    });
  }

  it("a shoulder wider than the leftover width is clamped (overshoot frame)", () => {
    const entry = swift.cases.overshoot;
    expect(numbers(islandPath(entry.geometry, entry.bounds))[0]).toBeCloseTo(0, 6);
  });

  it("empty bounds or size draw nothing", () => {
    const geometry = geometryFor("expanded", { width: 380, height: 180 });
    expect(islandPath(geometry, { width: 0, height: 300 })).toBe("");
    expect(islandClipPath({ ...geometry, width: 0 }, { width: 420, height: 300 })).toBe("none");
  });

  it("a negative radius from spring overshoot is normalised, not drawn inverted", () => {
    const geometry = { ...geometryFor("expanded", { width: 380, height: 180 }), bottomLeft: -3 };
    const path = islandPath(geometry, { width: 420, height: 300 });
    expect(path).not.toContain("NaN");
    expect(numbers(path).every(Number.isFinite)).toBe(true);
  });

  it("the style radii come from tokens", () => {
    expect(geometryFor("transient", { width: 1, height: 1 }).shoulder).toBe(0.5);
    expect(layout.islandStyle.expanded.shoulder).toBe(10);
  });
});

describe("island spring", () => {
  it("one spring moves width, height, radii and shoulder together, and ends on target", () => {
    const loop = new ManualLoop();
    const bounds = { width: 420, height: 300 };
    const paths: string[] = [];
    const island = new IslandMotion(geometryFor("collapsed", { width: 185, height: 32 }), {
      clock: loop,
      scheduler: loop,
      bounds: () => bounds,
      onPath: (path) => paths.push(path),
    });
    const target = geometryFor("expanded", { width: 380, height: 180 });
    island.moveTo(target, "open");

    const frame = 1 / 120;
    let widest = 0;
    let tallest = 0;
    for (let index = 0; index < 240; index += 1) {
      loop.advance(frame);
      widest = Math.max(widest, island.geometry.width);
      tallest = Math.max(tallest, island.geometry.height);
    }
    expect(widest).toBeGreaterThan(target.width);
    expect(tallest).toBeGreaterThan(target.height);
    expect(island.geometry).toEqual(vectorToGeometry(geometryToVector(target)));
    expect(island.path).toBe(islandPath(target, bounds));
    expect(paths.at(-1)).toBe(islandPath(target, bounds));
  });
});
