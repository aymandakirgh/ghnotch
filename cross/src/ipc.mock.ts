// The browser stand-in for the shell, so `pnpm dev` runs without Tauri. Scenarios come from the
// query string: ?battery=none|72|8|charging  &locale=de-DE  &hour=12|24  &now=2026-09-30T19:26
// &reduce=1  &contrast=1  &hold=collapsed|expanded|peek-music|peek-ai
// Settings window (settings.html): &keystore=none (no Secret Service)  &key=set  &endpoint=0
// &music=playing|paused (a track)  &endpoint=0 (none set)  &answer=<text>  &aierror=1 (the stream fails)
import type { A11yFlags } from "./a11y";
import type { AiIpc, StreamEvent } from "./ai/ipc";
import type { BatterySnapshot } from "./battery/types";
import { MirroredHistoryStorage } from "./ipc-history";
import type { AppSettings, HoldState, Ipc, Rect, SecretStatus } from "./ipc";
import type { MediaSource } from "./nowplaying/source";
import type { MediaEvent, MediaSnapshot } from "./nowplaying/types";

export interface MockTrack {
  title: string;
  artist: string;
  album: string;
  durationSecs: number;
  positionSecs: number;
  isPlaying: boolean;
}

export interface MockScenario {
  battery: BatterySnapshot;
  a11y: A11yFlags;
  locale: string;
  hourCycle: "h23" | "h12" | undefined;
  now: (() => Date) | undefined;
  hold: HoldState;
  track: MockTrack | null;
  endpointSet: boolean;
  answer: string;
  aiError: boolean;
  /** False: the OS has no credential store, so a key lives in memory only. */
  keystore: boolean;
  keySet: boolean;
}

const SAMPLE_TRACK: MockTrack = { title: "Night Drive", artist: "The Island Band", album: "Notch", durationSecs: 215, positionSecs: 62, isPlaying: true };
const SAMPLE_ANSWER =
  "Rome is the capital of Italy. It sits on the **Tiber** and has been the seat of government since 1871, when the kingdom made it the capital after unification.";

const FIXED_BATTERY: Record<string, BatterySnapshot> = {
  charging: { percent: 72, isCharging: true, isPluggedIn: true, minutesRemaining: 40, hasBattery: true },
  low: { percent: 8, isCharging: false, isPluggedIn: false, minutesRemaining: 15, hasBattery: true },
  none: { percent: 100, isCharging: false, isPluggedIn: true, minutesRemaining: null, hasBattery: false },
};
const DEFAULT_BATTERY: BatterySnapshot = { percent: 72, isCharging: false, isPluggedIn: false, minutesRemaining: 130, hasBattery: true };
const HOLDS: readonly HoldState[] = ["collapsed", "expanded", "peek-music", "peek-ai"];

export function scenarioFromQuery(search: string, navigatorLocale: string): MockScenario {
  const q = new URLSearchParams(search);
  const batteryParam = q.get("battery") ?? "";
  const numeric = Number(batteryParam);
  const battery = FIXED_BATTERY[batteryParam] ?? (batteryParam !== "" && Number.isFinite(numeric)
    ? { ...DEFAULT_BATTERY, percent: numeric }
    : DEFAULT_BATTERY);
  const fixed = q.get("now");
  const hour = q.get("hour");
  const holdParam = q.get("hold") as HoldState | null;
  const music = q.get("music");
  const hold = holdParam && HOLDS.includes(holdParam) ? holdParam : "collapsed";
  return {
    battery,
    a11y: { reduceMotion: q.get("reduce") === "1", highContrast: q.get("contrast") === "1" },
    locale: q.get("locale") ?? navigatorLocale,
    hourCycle: hour === "24" ? "h23" : hour === "12" ? "h12" : undefined,
    now: fixed ? () => new Date(fixed) : undefined,
    hold,
    // A music peek has no meaning without a track.
    track: music === "paused" ? { ...SAMPLE_TRACK, isPlaying: false } : music === "playing" || hold === "peek-music" ? SAMPLE_TRACK : null,
    endpointSet: q.get("endpoint") !== "0",
    answer: q.get("answer") ?? SAMPLE_ANSWER,
    aiError: q.get("aierror") === "1",
    keystore: q.get("keystore") !== "none",
    keySet: q.get("key") === "set",
  };
}

const CHUNK_CHARS = 6;
const CHUNK_MS = 70;
const THINK_MS = 500;

/** A model that answers with `answer`, a few characters at a time, or fails with `error`. */
export function createMockAi(options: { answer: string; error?: string | undefined; chunkMs?: number; thinkMs?: number }): AiIpc & { readonly prompts: string[] } {
  const timers = new Map<string, ReturnType<typeof setTimeout>>();
  const prompts: string[] = [];
  let counter = 0;
  const { chunkMs = CHUNK_MS, thinkMs = THINK_MS } = options;
  return {
    prompts,
    async aiStream(prompt, onEvent) {
      prompts.push(prompt);
      const id = String(++counter);
      const emit = (event: StreamEvent): void => onEvent(event);
      if (options.error !== undefined) {
        timers.set(id, setTimeout(() => emit({ type: "error", message: options.error as string }), thinkMs));
        return id;
      }
      const pieces = options.answer.match(new RegExp(`[\\s\\S]{1,${CHUNK_CHARS}}`, "g")) ?? [];
      const step = (index: number): void => {
        if (index >= pieces.length) {
          emit({ type: "done" });
          timers.delete(id);
          return;
        }
        emit({ type: "delta", text: pieces[index] as string });
        timers.set(id, setTimeout(() => step(index + 1), chunkMs));
      };
      timers.set(id, setTimeout(() => step(0), thinkMs));
      return id;
    },
    async aiCancel(streamId) {
      clearTimeout(timers.get(streamId));
      timers.delete(streamId);
    },
  };
}

const artSvg = (): string =>
  `data:image/svg+xml,${encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 8"><rect width="8" height="8" fill="#c0442e"/><circle cx="4" cy="4" r="2.4" fill="#f2c14e"/></svg>')}`;

/** A player that holds one track and reacts to the controls. */
export function createMockMedia(track: MockTrack | null, nowMs: () => number = Date.now): MediaSource {
  const handlers = new Set<(event: MediaEvent) => void>();
  let current = track;
  let elapsed = track?.positionSecs ?? 0;
  let capturedAtMs = nowMs();
  const snapshot = (reason: MediaEvent["reason"]): MediaEvent => {
    if (current === null) return { reason, state: null };
    const state: MediaSnapshot = {
      appId: "Spotify.exe",
      title: current.title,
      artist: current.artist,
      album: current.album,
      status: current.isPlaying ? "playing" : "paused",
      playing: current.isPlaying,
      hasTrack: true,
      elapsed,
      duration: current.durationSecs,
      capturedAtMs,
      controls: { playPause: true, next: true, previous: true, seek: true },
      artKey: "mock-art",
    };
    return { reason, state };
  };
  const push = (reason: MediaEvent["reason"]): void => handlers.forEach((handler) => handler(snapshot(reason)));
  return {
    start: async () => undefined,
    snapshot: async () => snapshot("initial"),
    subscribe: async (handler) => {
      handlers.add(handler);
      return () => void handlers.delete(handler);
    },
    playPause: async () => {
      if (!current) return false;
      const now = nowMs();
      if (current.isPlaying) elapsed += (now - capturedAtMs) / 1000;
      capturedAtMs = now;
      current = { ...current, isPlaying: !current.isPlaying };
      push("playbackInfo");
      return true;
    },
    next: async () => current !== null,
    previous: async () => current !== null,
    seek: async (seconds) => {
      elapsed = seconds;
      capturedAtMs = nowMs();
      push("timelineProperties");
      return current !== null;
    },
    artUrl: () => artSvg(),
  };
}

export interface MockIpc extends Ipc {
  /** Every rect the island reported, for tests and the dev overlay. */
  readonly rects: Rect[];
  readonly focusable: boolean[];
  /** Pins reported with the rects, newest last. */
  readonly pins: boolean[];
  readonly settingsOpened: number[];
  /** What the Settings window saved, newest last. */
  readonly saved: AppSettings[];
  /** Times the history was cleared or forgotten through Settings. */
  readonly forgotten: number[];
  collapse(): void;
}

type MockOptions = Partial<Pick<MockScenario, "track" | "endpointSet" | "answer" | "aiError" | "keystore" | "keySet">> & { ai?: AiIpc; media?: MediaSource };

export function createMockIpc(
  scenario: Pick<MockScenario, "battery" | "a11y">,
  work = { width: 1440, height: 900 },
  options: MockOptions = {},
): MockIpc {
  const collapseHandlers = new Set<() => void>();
  const forgottenHandlers = new Set<() => void>();
  const rects: Rect[] = [];
  const focusable: boolean[] = [];
  const pins: boolean[] = [];
  const settingsOpened: number[] = [];
  let settings: AppSettings = {
    endpoint: options.endpointSet === false ? { baseURL: "", model: "" } : { baseURL: "https://api.example.test/v1", model: "mock" },
    historyEnabled: true,
    display: "primaryOnly",
    autostart: false,
    remoteCoverArt: false,
  };
  const saved: AppSettings[] = [];
  const forgotten: number[] = [];
  let entries: string[] = [];
  // Without a Secret Service the shell keeps the key in memory and says it will not survive a restart.
  const keystore = options.keystore !== false;
  let keySet = options.keySet === true;
  const secret = (): SecretStatus => ({
    present: keySet,
    remembered: keySet && keystore,
    storeAvailable: keystore,
    reason: keystore ? null : "No Secret Service is running.",
  });
  const forget = (): void => {
    entries = [];
    forgotten.push(Date.now());
    forgottenHandlers.forEach((handler) => handler());
  };
  return {
    rects,
    focusable,
    pins,
    settingsOpened,
    saved,
    forgotten,
    getBattery: async () => scenario.battery,
    onBattery: async () => () => undefined,
    getA11y: async () => scenario.a11y,
    onA11y: async () => () => undefined,
    getWorkArea: async () => work,
    setIslandRect: async (rect, _expanded, pinned) => void (rects.push(rect), pins.push(pinned)),
    setFocusable: async (value) => void focusable.push(value),
    onCollapse: async (handler) => {
      collapseHandlers.add(handler);
      return () => collapseHandlers.delete(handler);
    },
    collapse: () => collapseHandlers.forEach((handler) => handler()),
    ai: options.ai ?? createMockAi({ answer: options.answer ?? SAMPLE_ANSWER, error: options.aiError ? "Could not reach the server." : undefined }),
    media: options.media ?? createMockMedia(options.track ?? null),
    getSettings: async () => settings,
    setSettings: async (next) => {
      const historyFlipped = next.historyEnabled !== settings.historyEnabled;
      settings = { ...next, endpoint: { baseURL: next.endpoint.baseURL.trim(), model: next.endpoint.model.trim() } };
      saved.push(settings);
      if (historyFlipped) forget();
      return settings;
    },
    secretStatus: async () => secret(),
    secretSet: async (key) => {
      keySet = key.trim() !== "";
      return secret();
    },
    secretClear: async () => {
      keySet = false;
      return secret();
    },
    clearHistory: async () => forget(),
    quit: async () => undefined,
    openHistory: () =>
      MirroredHistoryStorage.open({
        list: async () => [...entries],
        add: async (command) => void entries.unshift(command),
      }),
    onHistoryForgotten: async (handler) => {
      forgottenHandlers.add(handler);
      return () => forgottenHandlers.delete(handler);
    },
    openSettings: async () => void settingsOpened.push(Date.now()),
    appReady: async () => undefined,
  };
}

