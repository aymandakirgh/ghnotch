import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import {
  artSource,
  clampNonNegative,
  elapsedAt,
  fractionFromX,
  interpolatedElapsed,
  marqueeOffset,
  progress,
  progressAt,
  remainingLabel,
  sanitize,
  seekTarget,
  sinceCapture,
  sourceName,
  timeLabel,
  trackIdentity,
} from "./logic";
import { activitySnapshot, reduceEvent, withSeek } from "./model";
import type { MediaEvent, MediaSnapshot } from "./types";

type Num = number | "nan" | "inf" | "-inf";
interface Case {
  fn: string;
  expected: number | string | null;
  [key: string]: unknown;
}

const fixture = JSON.parse(readFileSync(join(import.meta.dirname, "../../fixtures/nowplaying.json"), "utf8")) as {
  cases: Case[];
};
const num = (v: unknown): number => (v === "nan" ? NaN : v === "inf" ? Infinity : v === "-inf" ? -Infinity : (v as number));

function check(name: string, actual: number | string, expected: number | string | null): void {
  if (expected === null) expect(Number.isNaN(actual), name).toBe(true);
  else expect(actual, name).toBe(expected);
}

describe("fixtures/nowplaying.json (Swift oracle)", () => {
  const byFn = (fn: string) => fixture.cases.filter((c) => c.fn === fn);

  it("covers every case of the fixture, none skipped", () => {
    const known = new Set(["interpolatedElapsed", "progress", "timeLabel", "marqueeOffset"]);
    expect(fixture.cases.filter((c) => !known.has(c.fn))).toEqual([]);
    expect(fixture.cases.length).toBeGreaterThan(90);
  });

  const timeline = (c: Case) => ({
    // NowPlayingState.init clamps both to >= 0 before the logic sees them.
    elapsed: clampNonNegative(num(c.elapsed)),
    duration: clampNonNegative(num(c.duration)),
    playing: c.playing as boolean,
  });

  it("interpolatedElapsed", () => {
    const cases = byFn("interpolatedElapsed");
    expect(cases.length).toBeGreaterThan(20);
    for (const c of cases) check(JSON.stringify(c), interpolatedElapsed(timeline(c), num(c.sinceCapture)), c.expected);
  });

  it("progress", () => {
    const cases = byFn("progress");
    expect(cases.length).toBeGreaterThan(10);
    for (const c of cases) check(JSON.stringify(c), progress(timeline(c), num(c.sinceCapture)), c.expected);
  });

  it("timeLabel", () => {
    const cases = byFn("timeLabel");
    expect(cases.length).toBeGreaterThanOrEqual(34);
    for (const c of cases) check(JSON.stringify(c), timeLabel(num(c.seconds)), c.expected);
  });

  it("marqueeOffset, including the signed zeros and the null (NaN) cases", () => {
    const cases = byFn("marqueeOffset");
    expect(cases.length).toBeGreaterThanOrEqual(30);
    for (const c of cases) {
      check(
        JSON.stringify(c),
        marqueeOffset(num(c.textWidth), num(c.containerWidth), num(c.gap), num(c.speed), num(c.elapsed)),
        c.expected,
      );
    }
  });
});

const snap = (over: Partial<MediaSnapshot> = {}): MediaSnapshot => ({
  appId: "Spotify.exe",
  title: "Song",
  artist: "Artist",
  album: "Album",
  status: "playing",
  playing: true,
  hasTrack: true,
  elapsed: 30,
  duration: 200,
  capturedAtMs: 1_000_000,
  controls: { playPause: true, next: true, previous: true, seek: true },
  artKey: "abc",
  ...over,
});

describe("guards against bad payloads", () => {
  it("non-finite and negative numbers become 0, never NaN in the UI", () => {
    const s = sanitize(snap({ elapsed: NaN, duration: Infinity, capturedAtMs: -Infinity }));
    expect(s).not.toBeNull();
    expect(s?.elapsed).toBe(0);
    expect(s?.duration).toBe(0);
    expect(s?.capturedAtMs).toBe(0);
    expect(sanitize(snap({ elapsed: -5 }))?.elapsed).toBe(0);
  });

  it("a duration above 30 days (a live stream reporting i64::MAX) is unknown, so there is no bar", () => {
    const huge = sanitize(snap({ duration: 9.2e18, elapsed: 9.2e18 }));
    expect(huge?.duration).toBe(0);
    expect(huge?.elapsed).toBe(0);
    expect(progressAt(huge!, 5_000_000)).toBe(0);
    expect(seekTarget(huge!, 0.5)).toBeNull();
    expect(remainingLabel(huge!.duration, 10)).toBe("");
    expect(sanitize(snap({ duration: 30 * 86_400 }))?.duration).toBe(30 * 86_400);
  });

  it("elapsed is held inside the duration", () => {
    expect(sanitize(snap({ elapsed: 250, duration: 200 }))?.elapsed).toBe(200);
  });

  it("a session with no title and no artist is no track", () => {
    expect(sanitize(snap({ title: "  ", artist: null }))).toBeNull();
    expect(sanitize(snap({ title: null, artist: "A" }))).not.toBeNull();
    expect(sanitize(null)).toBeNull();
    expect(reduceEvent({ reason: "initial", state: null })).toBeNull();
  });

  it("controls default to off, so a missing field never enables a button", () => {
    const s = sanitize(snap({ controls: undefined as never }));
    expect(s?.controls).toEqual({ playPause: false, next: false, previous: false, seek: false });
  });

  it("a clock that moved backwards or jumped a year does not rewind or fast-forward the bar", () => {
    const s = sanitize(snap())!;
    expect(sinceCapture(s, s.capturedAtMs - 60_000)).toBe(0);
    expect(sinceCapture(s, s.capturedAtMs + 400 * 86_400_000)).toBe(0);
    expect(sinceCapture(s, NaN)).toBe(0);
    expect(elapsedAt(s, s.capturedAtMs + 5000)).toBe(35);
    expect(elapsedAt({ ...s, playing: false }, s.capturedAtMs + 5000)).toBe(30);
    expect(elapsedAt(s, s.capturedAtMs + 500_000)).toBe(200);
  });

  it("progress for drawing stays in 0..1", () => {
    const s = sanitize(snap())!;
    expect(progressAt(s, s.capturedAtMs)).toBeCloseTo(0.15);
    expect(progressAt(s, s.capturedAtMs + 1e9)).toBe(1);
  });
});

describe("seek and scrub", () => {
  const s = sanitize(snap())!;
  it("maps a pointer x to a fraction and refuses bad input", () => {
    expect(fractionFromX(50, 200)).toBe(0.25);
    expect(fractionFromX(-10, 200)).toBe(0);
    expect(fractionFromX(900, 200)).toBe(1);
    expect(fractionFromX(5, 0)).toBe(0);
    expect(fractionFromX(NaN, 200)).toBe(0);
  });

  it("seeks only when the player allows it and the length is known", () => {
    expect(seekTarget(s, 0.5)).toBe(100);
    expect(seekTarget(s, 7)).toBe(200);
    expect(seekTarget(s, NaN)).toBeNull();
    expect(seekTarget({ ...s, controls: { ...s.controls, seek: false } }, 0.5)).toBeNull();
    expect(seekTarget({ ...s, duration: 0 }, 0.5)).toBeNull();
  });

  it("an optimistic seek moves the bar to the target until the next event", () => {
    const moved = withSeek(s, 100, 2_000_000);
    expect(elapsedAt(moved, 2_003_000)).toBe(103);
  });
});

describe("identity and phase for the island", () => {
  it("matches NowPlayingState.trackIdentity: unit-separator join, null without title and artist", () => {
    expect(trackIdentity({ appId: "a", title: "t", artist: "r", album: "l" })).toBe("a\u001ft\u001fr\u001fl");
    expect(trackIdentity({ appId: null, title: "", artist: "", album: "l" })).toBeNull();
  });

  it("maps playing, paused and none", () => {
    const playing = sanitize(snap())!;
    expect(activitySnapshot(playing)).toEqual({ phase: "playing", trackIdentity: playing.identity });
    expect(activitySnapshot({ ...playing, playing: false }).phase).toBe("paused");
    expect(activitySnapshot(null)).toEqual({ phase: "none", trackIdentity: null });
  });

  it("position updates keep the identity, so they never peek; a new title does", () => {
    const a = sanitize(snap())!;
    expect(sanitize(snap({ elapsed: 90 }))!.identity).toBe(a.identity);
    expect(sanitize(snap({ title: "Other" }))!.identity).not.toBe(a.identity);
  });

  it("the event wrapper accepts the payload shape of ghn-media-changed", () => {
    const event: MediaEvent = { reason: "mediaProperties", state: snap() };
    expect(reduceEvent(event)?.title).toBe("Song");
  });
});

describe("cover art policy (ARCHITECTURE 8.1)", () => {
  it("local art is always shown", () => {
    expect(artSource({ artKey: "k", artUrl: null }, false)).toEqual({ kind: "local", key: "k" });
    expect(artSource({ artKey: "k", artUrl: "https://x/y.jpg" }, false)).toEqual({ kind: "local", key: "k" });
  });
  it("remote art only when the setting allows it, and only http(s)", () => {
    const remote = { artKey: null, artUrl: "https://cdn.example/cover.jpg" };
    expect(artSource(remote, false)).toBeNull();
    expect(artSource(remote, true)).toEqual({ kind: "remote", url: "https://cdn.example/cover.jpg" });
    expect(artSource({ artKey: null, artUrl: "file:///etc/passwd" }, true)).toBeNull();
    expect(artSource({ artKey: null, artUrl: "javascript:alert(1)" }, true)).toBeNull();
    expect(artSource({ artKey: null, artUrl: null }, true)).toBeNull();
  });
});

describe("source app name", () => {
  it("reads a name from Windows and MPRIS ids", () => {
    expect(sourceName("Spotify.exe")).toBe("Spotify");
    expect(sourceName("SpotifyAB.SpotifyMusic_zpdnekdrzrea0!Spotify")).toBe("Spotify");
    expect(sourceName("org.mpris.MediaPlayer2.vlc")).toBe("Vlc");
    expect(sourceName(null)).toBe("");
    expect(sourceName("")).toBe("");
  });
});
