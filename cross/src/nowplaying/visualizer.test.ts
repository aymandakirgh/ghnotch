import { describe, expect, it } from "vitest";
import { accentFromPixels, averageOfPixels, contrastOnBlack, hsbOf, lifted, makeRGB, rgbOf } from "./artwork-color";
import { BAR_COUNT } from "./constants";
import { barsSettled, barTargets, smoothed, stepBars } from "./visualizer";

describe("bars (honestly not audio-reactive)", () => {
  it("are flat when nothing plays, with no audio input anywhere in the signature", () => {
    expect(barTargets(BAR_COUNT, 12.3, false)).toEqual([0, 0, 0, 0]);
    expect(barTargets(BAR_COUNT, NaN, true)).toEqual([0, 0, 0, 0]);
    expect(barTargets(0, 1, true)).toEqual([]);
  });

  it("depend on time only, stay in 0..1, and are deterministic", () => {
    for (let t = 0; t < 30; t += 0.7) {
      const a = barTargets(BAR_COUNT, t, true);
      expect(a).toEqual(barTargets(BAR_COUNT, t, true));
      for (const v of a) {
        expect(v).toBeGreaterThanOrEqual(0);
        expect(v).toBeLessThanOrEqual(1);
      }
    }
  });

  it("rise faster than they fall and settle after pausing", () => {
    expect(smoothed([0], [1], 0.55, 0.18)[0]).toBeCloseTo(0.55);
    expect(smoothed([1], [0], 0.55, 0.18)[0]).toBeCloseTo(0.82);
    let bars = stepBars([0, 0, 0, 0], BAR_COUNT, 1, true);
    expect(barsSettled(bars)).toBe(false);
    for (let i = 0; i < 80; i += 1) bars = stepBars(bars, BAR_COUNT, 2 + i, false);
    expect(barsSettled(bars)).toBe(true);
    expect(smoothed([1, 2], [1], 0.5, 0.5)).toEqual([1]);
  });
});

describe("accent from the cover", () => {
  it("averages alpha-weighted and ignores fully transparent pixels", () => {
    const px = [255, 0, 0, 255, 0, 0, 255, 0];
    expect(averageOfPixels(px)).toEqual(makeRGB(1, 0, 0));
    expect(averageOfPixels([1, 2, 3, 0])).toBeNull();
    expect(averageOfPixels([])).toBeNull();
    expect(accentFromPixels([0, 0, 0, 0])).toBeNull();
  });

  it("lifts a dark cover until it reads on black, and leaves a bright one alone", () => {
    const dark = makeRGB(0.1, 0.05, 0.3);
    expect(contrastOnBlack(dark)).toBeLessThan(4.5);
    const up = lifted(dark);
    expect(contrastOnBlack(up)).toBeGreaterThanOrEqual(4.5);
    const bright = makeRGB(0.9, 0.8, 0.2);
    expect(lifted(bright)).toBe(bright);
    expect(contrastOnBlack(lifted(makeRGB(0, 0, 0)))).toBeGreaterThanOrEqual(4.5);
  });

  it("round-trips hue, saturation and brightness", () => {
    for (const c of [makeRGB(0.2, 0.6, 0.9), makeRGB(0.9, 0.3, 0.1), makeRGB(0.4, 0.4, 0.8)]) {
      const { hue, saturation, brightness } = hsbOf(c);
      const back = rgbOf(hue, saturation, brightness);
      expect(back.red).toBeCloseTo(c.red, 6);
      expect(back.green).toBeCloseTo(c.green, 6);
      expect(back.blue).toBeCloseTo(c.blue, 6);
    }
  });
});
