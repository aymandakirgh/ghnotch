// Typed wrapper over the shell's commands and events. The names below are what src-tauri exposes
// (commands/{env,battery,window,ai,history,settings,media}.rs); the browser gets ipc.mock.ts.
//
// Commands: env_info, battery_snapshot, app_ready, island_set_rect, island_set_state,
// open_settings, ai_stream, ai_cancel, history_{list,add}, settings_get, media_*.
// Events: ghn://battery, ghn://a11y, ghn://collapse (Windows click-away), history-forgotten.
import { Channel, invoke, isTauri } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import type { A11yFlags } from "./a11y";
import type { AiIpc, StreamEvent } from "./ai/ipc";
import type { BatterySnapshot } from "./battery/types";
import { MirroredHistoryStorage } from "./ipc-history";
import { tauriMediaSource, type MediaSource } from "./nowplaying/source";

export interface Size {
  width: number;
  height: number;
}

export interface Rect extends Size {
  x: number;
  y: number;
}

export type Unlisten = () => void;

/** The part of `settings.json` the island reads (the key is never part of it). */
export interface AppSettings {
  endpoint: { baseURL: string; model: string };
  historyEnabled: boolean;
  remoteCoverArt: boolean;
}

export type HoldState = "collapsed" | "expanded" | "peek-music" | "peek-ai";

/** `env_info`: read once at start. `fake` is only present under `--fake-data`. */
export interface EnvInfo {
  os: string;
  reduceMotion: boolean;
  highContrast: boolean;
  locale: string | null;
  fakeData: boolean;
  hold: HoldState | null;
  fake: null | {
    nowEpochMs: number;
    timeZone: string;
    track: { title: string; artist: string; album: string; durationSecs: number; positionSecs: number; isPlaying: boolean };
    aiPrompt: string;
    aiAnswer: string;
  };
}

export interface Ipc {
  getBattery(): Promise<BatterySnapshot>;
  onBattery(handler: (battery: BatterySnapshot) => void): Promise<Unlisten>;
  getA11y(): Promise<A11yFlags>;
  onA11y(handler: (flags: A11yFlags) => void): Promise<Unlisten>;
  /** Work area of the display hosting the island, CSS px. */
  getWorkArea(): Promise<Size>;
  /** The drawn island, in window CSS px: the shell uses it for click-through and click-away. */
  setIslandRect(rect: Rect, expanded: boolean, pinned: boolean): Promise<void>;
  /** The command bar needs key presses: the window takes focus until the island is left. */
  setFocusable(focusable: boolean): Promise<void>;
  /** The native side saw a click outside the expanded island. */
  onCollapse(handler: () => void): Promise<Unlisten>;
  ai: AiIpc;
  media: MediaSource;
  getSettings(): Promise<AppSettings>;
  /** The history as the Rust side holds it now; later changes go through the returned storage. */
  openHistory(): Promise<MirroredHistoryStorage>;
  /** Settings turned history off or cleared it: every list in a webview must be dropped. */
  onHistoryForgotten(handler: () => void): Promise<Unlisten>;
  openSettings(): Promise<void>;
  /** Called after the first painted frame (the CI ready file waits for it). */
  appReady(): Promise<void>;
}

export const EVENTS = {
  battery: "ghn://battery",
  a11y: "ghn://a11y",
  collapse: "ghn://collapse",
  historyForgotten: "history-forgotten",
} as const;

// island_set_state takes the whole interaction; the two callers each own half of it.
const interaction = { expanded: false, pinned: false, keyboard: false };
let sentInteraction = "";
const pushInteraction = async (): Promise<void> => {
  const key = JSON.stringify(interaction);
  if (key === sentInteraction) return;
  sentInteraction = key;
  await invoke("island_set_state", { interaction });
};

const tauriAi: AiIpc = {
  async aiStream(prompt, onEvent) {
    const channel = new Channel<StreamEvent>();
    channel.onmessage = onEvent;
    return String(await invoke<number>("ai_stream", { prompt, channel }));
  },
  aiCancel: (streamId) => invoke("ai_cancel", { streamId: Number(streamId) }),
};

export const tauriIpc: Ipc = {
  getBattery: () => invoke<BatterySnapshot>("battery_snapshot"),
  onBattery: (handler) => listen<BatterySnapshot>(EVENTS.battery, (event) => handler(event.payload)),
  getA11y: async () => {
    const env = await getEnv();
    return { reduceMotion: env.reduceMotion, highContrast: env.highContrast };
  },
  onA11y: (handler) => listen<A11yFlags>(EVENTS.a11y, (event) => handler(event.payload)),
  getWorkArea: async () => ({ width: screen.availWidth, height: screen.availHeight }),
  setIslandRect: async (rect, expanded, pinned) => {
    interaction.expanded = expanded;
    interaction.pinned = pinned;
    await invoke("island_set_rect", { x: rect.x, y: rect.y, width: rect.width, height: rect.height });
    await pushInteraction();
  },
  setFocusable: async (focusable) => {
    interaction.keyboard = focusable;
    await pushInteraction();
  },
  onCollapse: (handler) => listen(EVENTS.collapse, () => handler()),
  ai: tauriAi,
  media: tauriMediaSource(),
  getSettings: () => invoke<AppSettings>("settings_get"),
  openHistory: () =>
    MirroredHistoryStorage.open({
      list: () => invoke<string[]>("history_list"),
      add: (command) => invoke("history_add", { command }),
    }),
  onHistoryForgotten: (handler) => listen(EVENTS.historyForgotten, () => handler()),
  openSettings: () => invoke("open_settings"),
  appReady: () => invoke("app_ready"),
};

export const getEnv = (): Promise<EnvInfo> => invoke<EnvInfo>("env_info");

export { isTauri };
