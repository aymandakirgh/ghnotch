// The Tauri side of Now Playing: commands from src-tauri/src/commands/media.rs and the event from
// crates/ghn-windows/src/media.rs. The hook takes a `MediaSource`, so tests and the browser mock
// can stand in for it.
import { convertFileSrc, invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import type { MediaEvent } from "./types";

export interface MediaSource {
  /** Start watching (idempotent). Rejects where no player source exists. */
  start(): Promise<void>;
  /** The current state without waiting for an event. */
  snapshot(): Promise<MediaEvent | null>;
  /** Returns an unsubscribe function. */
  subscribe(handler: (event: MediaEvent) => void): Promise<() => void>;
  playPause(): Promise<boolean>;
  next(): Promise<boolean>;
  previous(): Promise<boolean>;
  /** Absolute position in seconds. */
  seek(seconds: number): Promise<boolean>;
  /** URL the webview can load an `artKey` from (the `ghn-art` scheme). */
  artUrl(key: string): string;
}

const EVENT_NAME = "ghn-media-changed";
const ART_SCHEME = "ghn-art";

export function tauriMediaSource(): MediaSource {
  return {
    start: () => invoke<void>("media_start"),
    snapshot: () => invoke<MediaEvent | null>("media_snapshot"),
    subscribe: (handler) => listen<MediaEvent>(EVENT_NAME, (e) => handler(e.payload)),
    playPause: () => invoke<boolean>("media_play_pause"),
    next: () => invoke<boolean>("media_next"),
    previous: () => invoke<boolean>("media_previous"),
    seek: (seconds) => invoke<boolean>("media_seek", { seconds }),
    // convertFileSrc picks ghn-art://localhost/<key> or http://ghn-art.localhost/<key> per platform.
    artUrl: (key) => convertFileSrc(key, ART_SCHEME),
  };
}
