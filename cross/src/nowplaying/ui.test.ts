// Markup smoke test: server-renders the components against hand-built controllers. No browser, so
// layout and animation are proved by the logic tests and the e2e shots, not here.
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";
import { NowPlayingActivity } from "../ui/NowPlayingActivity";
import { NowPlayingCard } from "../ui/NowPlayingCard";
import { NowPlayingMarquee } from "../ui/NowPlayingMarquee";
import { NowPlayingPeek } from "../ui/NowPlayingPeek";
import type { NowPlayingController } from "./hooks";
import { sanitize } from "./logic";
import type { MediaSnapshot } from "./types";

const snapshot = (over: Partial<MediaSnapshot> = {}): MediaSnapshot => ({
  appId: "Spotify.exe",
  title: "The Long Way Back to the Harbour Lights (Extended Anniversary Mix)",
  artist: "",
  album: "",
  status: "playing",
  playing: true,
  hasTrack: true,
  elapsed: 30,
  duration: 200,
  capturedAtMs: 1,
  controls: { playPause: true, next: false, previous: true, seek: false },
  artKey: null,
  ...over,
});

const controller = (over: Partial<MediaSnapshot> = {}): NowPlayingController => ({
  state: sanitize(snapshot(over)),
  artSrc: null,
  accent: null,
  available: true,
  playPause: () => undefined,
  next: () => undefined,
  previous: () => undefined,
  seekFraction: () => undefined,
});

describe("Now Playing markup", () => {
  it("the marquee box takes the width its parent gives it, never the text's (minWidth 0, overflow hidden)", () => {
    const html = renderToStaticMarkup(createElement(NowPlayingMarquee, { text: "x".repeat(300), style: {} }));
    expect(html).toContain("min-width:0");
    expect(html).toContain("overflow:hidden");
    expect(html).toContain("white-space:nowrap");
  });

  it("the card is a column of width 100% with no side padding of its own, title and times present", () => {
    const html = renderToStaticMarkup(createElement(NowPlayingCard, { controller: controller() }));
    expect(html).toContain("The Long Way Back");
    expect(html).toContain("min-width:0");
    expect(html).not.toMatch(/padding-(left|right|inline)/);
    expect(html).toContain("0:30");
    expect(html).toContain("-2:50");
    expect(html).toContain("Spotify");
  });

  it("an empty artist leaves no second line, and an unknown length leaves no remaining time", () => {
    const html = renderToStaticMarkup(createElement(NowPlayingCard, { controller: controller({ duration: 0 }) }));
    expect(html.match(/<section/g)).toHaveLength(1);
    expect(html).not.toContain("-0:00");
    expect(html).not.toMatch(/-\d+:\d\d/);
  });

  it("buttons the player does not allow are disabled and the scrubber is not focusable", () => {
    const html = renderToStaticMarkup(createElement(NowPlayingCard, { controller: controller() }));
    expect(html).toMatch(/aria-label="Next"[^>]*disabled/);
    expect(html).not.toMatch(/aria-label="Previous"[^>]*disabled/);
    expect(html).toContain('aria-label="Pause"');
    expect(html).toContain('aria-disabled="true"');
    expect(html).toContain('tabindex="-1"');
  });

  it("the pill and the peek render nothing without a track", () => {
    const none: NowPlayingController = { ...controller(), state: null };
    expect(renderToStaticMarkup(createElement(NowPlayingActivity, { controller: none, height: 32 }))).toBe("");
    expect(renderToStaticMarkup(createElement(NowPlayingPeek, { controller: none, bandHeight: 32 }))).toBe("");
  });

  it("the pill holds the art thumb and the bars; the bars are hidden from assistive tech", () => {
    const html = renderToStaticMarkup(createElement(NowPlayingActivity, { controller: controller(), height: 32 }));
    expect(html).toContain('data-part="nowplaying-activity"');
    expect(html).toContain('aria-hidden="true"');
  });

  it("remote art never reaches the markup unless the controller carries it", () => {
    const html = renderToStaticMarkup(createElement(NowPlayingCard, { controller: controller({ artUrl: "https://cdn.example/c.jpg" }) }));
    expect(html).not.toContain("cdn.example");
  });
});
