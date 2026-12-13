import { MS_PER_SECOND } from "./constants";

/** Schedules `action` after `seconds` and returns a cancel handle. Injected so tests own time. */
export interface Clock {
  after(seconds: number, action: () => void): () => void;
}

export const systemClock: Clock = {
  after(seconds, action) {
    const handle = setTimeout(action, seconds * MS_PER_SECOND);
    return () => clearTimeout(handle);
  },
};
