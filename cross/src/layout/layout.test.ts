import { describe, expect, it } from "vitest";
import { NotchLayout, fallbackHeight, fallbackWidth, usesRowLayout } from "./layout";
import { nowPlayingPeek } from "../state/nowplaying";
import { aiAnswerPeek } from "../state/ai";
import { activity, peek, type NotchState } from "../state/types";
import { layout as tokens } from "../tokens";

// Expected values are hand-derived from the Swift formulas (NotchLayoutTests, IslandGeometryTests)
// for a 1920x1032 work area and the 185x32 pill. No oracle fixture exists for layout.
const workArea = { x: 0, y: 0, width: 1920, height: 1032 };
const pill = new NotchLayout({ workArea });
const hud: NotchState = { kind: "hud", hud: "volume" };
const music = activity("nowplaying");
const plainPeek = peek("demo");

describe("tokens", () => {
  it("the pill is the Mac's no-notch fallback", () => {
    expect(fallbackWidth).toBe(185);
    expect(fallbackHeight).toBe(32);
    expect(tokens.fallbackWidth).toBe(fallbackWidth);
  });
});

describe("panel envelope", () => {
  it("is the expanded width, tall enough for the content cap, flush with the top, centred", () => {
    expect(pill.maxExpandedContentHeight).toBe(619); // floor(1032 * 0.6)
    expect(pill.panelFrame()).toEqual({ x: 770, y: 0, width: 380, height: 651 });
  });

  it("follows the work area origin (a taskbar on top moves it down)", () => {
    const shifted = new NotchLayout({ workArea: { x: 1920, y: 40, width: 2560, height: 1400 } });
    const panel = shifted.panelFrame();
    expect(panel.y).toBe(40);
    expect(panel.x + panel.width / 2).toBe(1920 + 1280);
  });

  it("honours the width override and ignores non-positive ones", () => {
    expect(pill.notchWidth(320)).toBe(320);
    expect(pill.notchWidth(0)).toBe(185);
    expect(pill.notchWidth(-10)).toBe(185);
    expect(pill.panelFrame(500).width).toBe(500);
  });
});

describe("island size per state", () => {
  it("collapsed is the pill", () => {
    expect(pill.islandSize({ kind: "collapsed" })).toEqual({ width: 185, height: 32 });
  });

  it("transients grow wings and dip below the pill, clamped to the panel", () => {
    expect(pill.islandSize(hud)).toEqual({ width: 361, height: 40 }); // 185 + 2*88
    expect(pill.islandSize(music)).toEqual({ width: 297, height: 40 }); // 185 + 2*56
    expect(pill.islandSize(plainPeek)).toEqual({ width: 380, height: 40 }); // 185 + 2*108 = 401 > 380
  });

  it("an activity is narrower than a hud and wider than the pill", () => {
    expect(pill.islandSize(music).width).toBeLessThan(pill.islandSize(hud).width);
    expect(pill.islandSize(music).width).toBeGreaterThan(pill.islandSize({ kind: "collapsed" }).width);
  });

  it("expanded tracks the content height up to the cap and floors at the pill height", () => {
    expect(pill.islandSize({ kind: "expanded" }, { contentHeight: 220 })).toEqual({ width: 380, height: 252 });
    expect(pill.islandSize({ kind: "expanded" }, { contentHeight: 10_000 }).height).toBe(651);
    expect(pill.islandSize({ kind: "expanded" }, { contentHeight: -50 }).height).toBe(32);
    expect(pill.islandSize({ kind: "expanded" }, { contentHeight: Number.NaN }).height).toBe(32);
    expect(pill.islandSize({ kind: "expanded" }, { contentHeight: Number.POSITIVE_INFINITY }).height).toBe(651);
  });

  it("a wider override than the expanded surface widens the expanded island", () => {
    expect(pill.islandSize({ kind: "expanded" }, { override: 420, contentHeight: 200 }).width).toBe(420);
  });

  it("never exceeds the envelope", () => {
    const panel = pill.panelFrame();
    const states: NotchState[] = [{ kind: "collapsed" }, plainPeek, hud, music, { kind: "expanded" }];
    for (const state of states) {
      const size = pill.islandSize(state, { contentHeight: 10_000 });
      expect(size.width).toBeLessThanOrEqual(panel.width);
      expect(size.height).toBeLessThanOrEqual(panel.height);
    }
  });

  it("widths run collapsed < transient <= expanded", () => {
    const collapsed = pill.islandSize({ kind: "collapsed" }).width;
    const transient = pill.islandSize(hud).width;
    const expanded = pill.islandSize({ kind: "expanded" }, { contentHeight: 300 }).width;
    expect(collapsed).toBeLessThan(transient);
    expect(transient).toBeLessThanOrEqual(expanded);
  });

  it("uses a notch of any size when given one", () => {
    const wide = new NotchLayout({ workArea, notch: { width: 260, height: 42 } });
    expect(wide.islandSize({ kind: "collapsed" })).toEqual({ width: 260, height: 42 });
  });
});

describe("row-layout peeks", () => {
  const track = peek(nowPlayingPeek("t").id, 3);
  const answer = peek(aiAnswerPeek(1).id, 4);

  it("flags the track and answer peeks only", () => {
    expect(usesRowLayout(track)).toBe(true);
    expect(usesRowLayout(answer)).toBe(true);
    expect(usesRowLayout(plainPeek)).toBe(false);
    expect(usesRowLayout(music)).toBe(false);
  });

  it("hugs the row between the minimum and the maximum width", () => {
    expect(pill.islandSize(track, { peekTextWidth: 0 })).toEqual({ width: 233, height: 78 }); // 185 + 2*24, 32 + 46
    expect(pill.islandSize(track, { peekTextWidth: 150 })).toEqual({ width: 233, height: 78 }); // 2*16 + 28 + 10 + 150 = 220, below the minimum
    expect(pill.islandSize(track, { peekTextWidth: 150 })).toEqual({ width: 233, height: 78 });
    expect(pill.islandSize(track, { peekTextWidth: 200 })).toEqual({ width: 270, height: 78 }); // 2*16 + 28 + 10 + 200
    expect(pill.islandSize(track, { peekTextWidth: 500 })).toEqual({ width: 300, height: 78 });
  });

  it("sizes the answer peek like the track peek and survives bad widths", () => {
    expect(pill.islandSize(answer, { peekTextWidth: 150 })).toEqual(pill.nowPlayingPeekSize(150));
    expect(pill.nowPlayingPeekSize(Number.NaN).width).toBe(233);
    expect(pill.nowPlayingPeekSize(-5).width).toBe(233);
    expect(pill.nowPlayingPeekSize(Number.POSITIVE_INFINITY).width).toBe(233);
  });
});

describe("island geometry", () => {
  it("collapsed has the pill size, bottom radii and no shoulder", () => {
    expect(pill.islandGeometry({ kind: "collapsed" })).toEqual({
      width: 185,
      height: 32,
      topLeft: 0,
      topRight: 0,
      bottomLeft: 10,
      bottomRight: 10,
      shoulder: 0,
    });
  });

  it("radii and shoulder grow as the island opens", () => {
    const collapsed = pill.islandGeometry({ kind: "collapsed" });
    const transient = pill.islandGeometry(plainPeek);
    const expanded = pill.islandGeometry({ kind: "expanded" }, { contentHeight: 300 });
    expect(transient).toMatchObject({ bottomLeft: 14, shoulder: 6 });
    expect(expanded).toMatchObject({ bottomLeft: 22, bottomRight: 22, shoulder: 10, width: 380, height: 332 });
    expect(collapsed.bottomLeft).toBeLessThan(transient.bottomLeft);
    expect(transient.bottomLeft).toBeLessThan(expanded.bottomLeft);
  });

  it("takes each state's size from islandSize", () => {
    for (const state of [{ kind: "collapsed" }, plainPeek, hud, music, { kind: "expanded" }] as NotchState[]) {
      const size = pill.islandSize(state, { contentHeight: 300 });
      const geometry = pill.islandGeometry(state, { contentHeight: 300 });
      expect([geometry.width, geometry.height]).toEqual([size.width, size.height]);
    }
  });

  it("clamps radii to half the shorter side", () => {
    const tiny = new NotchLayout({ workArea, notch: { width: 185, height: 12 } });
    expect(tiny.islandGeometry({ kind: "collapsed" }).bottomLeft).toBe(6);
  });
});

describe("island rect", () => {
  it("is top-anchored and centred in the panel", () => {
    expect(pill.islandRect({ kind: "collapsed" })).toEqual({ x: 98, y: 0, width: 185, height: 32 }); // (380-185)/2 = 97.5
    expect(pill.islandRect({ kind: "expanded" }, { contentHeight: 220 })).toEqual({ x: 0, y: 0, width: 380, height: 252 });
  });
});

describe("collapsed pill content (ARCHITECTURE 8.1)", () => {
  it("puts the time at the left inset and the battery at the right inset", () => {
    const content = pill.pillContent(true);
    expect(content.time).toEqual({ x: 10, y: 0, width: 82.5, height: 32 });
    expect(content.battery).toEqual({ x: 92.5, y: 0, width: 82.5, height: 32 });
    expect(content.battery!.x + content.battery!.width).toBe(185 - 10);
  });

  it("hides the battery slot when the machine has none and keeps the time in place", () => {
    const content = pill.pillContent(false);
    expect(content.battery).toBeNull();
    expect(content.time).toEqual(pill.pillContent(true).time);
  });

  it("keeps both slots inside the pill and apart", () => {
    const content = pill.pillContent(true, 120);
    expect(content.time.x + content.time.width).toBeLessThanOrEqual(content.battery!.x);
    expect(content.battery!.x + content.battery!.width).toBeLessThanOrEqual(120);
  });
});
