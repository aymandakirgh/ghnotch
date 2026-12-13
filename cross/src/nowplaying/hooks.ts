import { useEffect, useRef, useState } from "react";
import { MS_PER_SECOND, SCRUB_FPS } from "./constants";
import { accentFromUrl, type RGB } from "./artwork-color";
import { reduceEvent, activitySnapshot, withSeek } from "./model";
import { artSource, seekTarget } from "./logic";
import type { MediaSource } from "./source";
import type { NowPlayingState } from "./types";
import type { NowPlayingSnapshot } from "../state";

/** Wall-clock milliseconds, refreshed at the scrubber's frame rate while `active`. */
export function useFrameClock(active: boolean): number {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    if (!active) return;
    setNow(Date.now());
    let raf = 0;
    let last = 0;
    const interval = MS_PER_SECOND / SCRUB_FPS;
    const tick = (t: number) => {
      if (t - last >= interval) {
        last = t;
        setNow(Date.now());
      }
      raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [active]);
  return now;
}

export interface NowPlayingOptions {
  /** The "remote cover art" setting. Off by default (ARCHITECTURE 8.1). */
  allowRemoteArt?: boolean;
  /** Feed `NowPlayingCoordinator.update`; called when the phase or the track changes. */
  onSnapshot?: (snapshot: NowPlayingSnapshot) => void;
}

export interface NowPlayingController {
  /** Null while nothing is playing. */
  state: NowPlayingState | null;
  /** Webview URL of the cover, or null. */
  artSrc: string | null;
  /** The cover's accent, lifted to read on black; null until it is known. */
  accent: RGB | null;
  /** False where the platform has no media source (the command refused to start). */
  available: boolean;
  playPause: () => void;
  next: () => void;
  previous: () => void;
  /** Seek to a fraction of the track. */
  seekFraction: (fraction: number) => void;
}

/** One watcher per mount: events in, sanitized state out, controls back. */
export function useNowPlaying(source: MediaSource, options: NowPlayingOptions = {}): NowPlayingController {
  const { allowRemoteArt = false, onSnapshot } = options;
  const [state, setState] = useState<NowPlayingState | null>(null);
  const [available, setAvailable] = useState(true);
  const [accent, setAccent] = useState<RGB | null>(null);
  const sawEvent = useRef(false);
  const latest = useRef<NowPlayingState | null>(null);
  latest.current = state;
  const report = useRef(onSnapshot);
  report.current = onSnapshot;

  useEffect(() => {
    let cancelled = false;
    let unlisten: (() => void) | null = null;
    sawEvent.current = false;
    void (async () => {
      try {
        unlisten = await source.subscribe((event) => {
          sawEvent.current = true;
          setState(reduceEvent(event));
        });
        if (cancelled) {
          unlisten();
          return;
        }
        await source.start();
        const first = await source.snapshot();
        // An event that arrived while the snapshot was in flight is newer than the snapshot.
        if (!cancelled && !sawEvent.current) setState(reduceEvent(first));
      } catch {
        if (!cancelled) setAvailable(false);
      }
    })();
    return () => {
      cancelled = true;
      unlisten?.();
    };
  }, [source]);

  const identity = state?.identity ?? null;
  const playing = state?.playing ?? false;
  useEffect(() => {
    // The coordinator needs the phase and the track only, not every position update.
    report.current?.(activitySnapshot(latest.current));
  }, [identity, playing]);

  const art = state ? artSource(state, allowRemoteArt) : null;
  const artSrc = art === null ? null : art.kind === "local" ? source.artUrl(art.key) : art.url;
  const accentKey = art === null ? null : art.kind === "local" ? art.key : art.url;
  useEffect(() => {
    setAccent(null);
    if (accentKey === null || artSrc === null) return;
    const abort = new AbortController();
    void accentFromUrl(accentKey, artSrc, abort.signal).then((color) => {
      if (!abort.signal.aborted) setAccent(color);
    });
    return () => abort.abort();
  }, [accentKey, artSrc]);

  const run = (command: () => Promise<boolean>) => () => void command().catch(() => undefined);

  return {
    state,
    artSrc,
    accent,
    available,
    playPause: run(() => source.playPause()),
    next: run(() => source.next()),
    previous: run(() => source.previous()),
    seekFraction: (fraction) => {
      const current = latest.current;
      const seconds = current ? seekTarget(current, fraction) : null;
      if (current === null || seconds === null) return;
      setState(withSeek(current, seconds, Date.now()));
      void source.seek(seconds).catch(() => undefined);
    },
  };
}
