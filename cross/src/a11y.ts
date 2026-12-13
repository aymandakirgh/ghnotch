// Reduce motion and high contrast: the OS flags (sent by the shell over IPC) OR-ed with the
// browser's own media queries, as ARCHITECTURE 1.1 and 1.2 decide.
import { useEffect, useState } from "react";
import type { Ipc } from "./ipc";

export interface A11yFlags {
  reduceMotion: boolean;
  highContrast: boolean;
}

export const NO_A11Y: A11yFlags = { reduceMotion: false, highContrast: false };

const MEDIA = {
  reduceMotion: "(prefers-reduced-motion: reduce)",
  highContrast: "(forced-colors: active)",
} as const;

const matches = (query: string): boolean => typeof matchMedia === "function" && matchMedia(query).matches;

export const mediaFlags = (): A11yFlags => ({
  reduceMotion: matches(MEDIA.reduceMotion),
  highContrast: matches(MEDIA.highContrast),
});

export const mergeFlags = (a: A11yFlags, b: A11yFlags): A11yFlags => ({
  reduceMotion: a.reduceMotion || b.reduceMotion,
  highContrast: a.highContrast || b.highContrast,
});

/** Live flags. Starts from `initial` (or the media queries) and follows both sources. */
export function useA11y(ipc: Ipc, initial?: A11yFlags): A11yFlags {
  const [os, setOs] = useState<A11yFlags>(NO_A11Y);
  const [media, setMedia] = useState<A11yFlags>(() => initial ?? mediaFlags());

  useEffect(() => {
    let live = true;
    let unlisten: (() => void) | undefined;
    void ipc.getA11y().then((value) => live && setOs(value)).catch(() => undefined);
    void ipc.onA11y((value) => live && setOs(value)).then((off) => {
      if (live) unlisten = off;
      else off();
    });
    const lists = Object.values(MEDIA).map((query) => (typeof matchMedia === "function" ? matchMedia(query) : null));
    const refresh = (): void => setMedia(mediaFlags());
    for (const list of lists) list?.addEventListener("change", refresh);
    return () => {
      live = false;
      unlisten?.();
      for (const list of lists) list?.removeEventListener("change", refresh);
    };
  }, [ipc]);

  return mergeFlags(os, media);
}
