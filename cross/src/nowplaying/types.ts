// Payload of the `ghn-media-changed` event (crates/ghn-windows/src/media.rs, serde camelCase) and
// the frontend's own sanitized state. Every number in the payload is finite on the Rust side; the
// frontend does not trust that and runs `sanitize` anyway.

export type PlaybackStatus = "closed" | "opened" | "changing" | "stopped" | "playing" | "paused";
export type ChangeReason = "timelineProperties" | "playbackInfo" | "mediaProperties" | "currentSession" | "initial";

export interface Controls {
  playPause: boolean;
  next: boolean;
  previous: boolean;
  seek: boolean;
}

export interface MediaSnapshot {
  appId: string | null;
  title: string | null;
  artist: string | null;
  album: string | null;
  status: PlaybackStatus;
  playing: boolean;
  hasTrack: boolean;
  elapsed: number;
  /** 0 when unknown (live streams, absurd values). */
  duration: number;
  /** Unix milliseconds of the capture. */
  capturedAtMs: number;
  controls: Controls;
  /** Served as `ghn-art://<key>`; null when the player gave no art. */
  artKey: string | null;
  /**
   * Remote cover URL. The Windows payload has none; the Linux source may send an http(s) URL from
   * `mpris:artUrl`. It is shown only when the "remote cover art" setting is on.
   */
  artUrl?: string | null;
}

export interface MediaEvent {
  reason: ChangeReason;
  /** null when no player is running. */
  state: MediaSnapshot | null;
}

/** What the UI renders from: clean strings, finite non-negative numbers, no null track. */
export interface NowPlayingState {
  title: string;
  artist: string;
  album: string;
  appId: string | null;
  playing: boolean;
  elapsed: number;
  duration: number;
  capturedAtMs: number;
  controls: Controls;
  artKey: string | null;
  artUrl: string | null;
  /** NowPlayingState.trackIdentity: same value on the Mac, so a track change peeks the same way. */
  identity: string;
}

export const NO_CONTROLS: Controls = { playPause: false, next: false, previous: false, seek: false };

/** Where the art comes from; remote only when the setting allows it (ARCHITECTURE 8.1). */
export type ArtSource = { kind: "local"; key: string } | { kind: "remote"; url: string };
