// The island's copy of the Rust history. Rust owns the list, the file and the privacy rules
// (ghn-core/history.rs); this class only lets the synchronous CommandHistoryStore read and write
// through the commands. It plays the part UserDefaults plays on the Mac: one stored list and an
// epoch. `forgotten()` is what the `history-forgotten` event calls, so a list the Settings window
// just wiped is dropped before the next keystroke and never written back.
import type { HistoryStorage } from "./command/history";

export interface HistoryBackend {
  list(): Promise<string[]>;
  add(command: string): Promise<unknown>;
}

export class MirroredHistoryStorage implements HistoryStorage {
  private entries: string[] | null;
  private epoch = 0;

  private constructor(
    private readonly backend: HistoryBackend,
    entries: string[],
  ) {
    this.entries = entries;
  }

  static async open(backend: HistoryBackend): Promise<MirroredHistoryStorage> {
    return new MirroredHistoryStorage(backend, await backend.list().catch(() => []));
  }

  /** Rust forgot the history (toggle flipped or cleared): drop the copy, bump the epoch. */
  forgotten(): void {
    this.entries = null;
    this.epoch += 1;
  }

  readEntries(): string[] | null {
    return this.entries === null ? null : [...this.entries];
  }

  /** The store writes the whole list; only a new newest entry is news for Rust. */
  writeEntries(entries: readonly string[]): void {
    const newest = entries[0];
    if (newest !== undefined && newest !== this.entries?.[0]) void this.backend.add(newest).catch(() => undefined);
    this.entries = [...entries];
  }

  /** The store dropped its list on a toggle: Rust already did the same before it emitted the event. */
  removeEntries(): void {
    this.entries = null;
  }

  readEpoch(): number {
    return this.epoch;
  }

  writeEpoch(epoch: number): void {
    this.epoch = epoch;
  }
}
