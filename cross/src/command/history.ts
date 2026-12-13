// Port of CommandHistory.swift: newest first, bounded, consecutive duplicates collapsed, plus an
// Up/Down cursor that returns to the live draft. The store below carries the Mac privacy rules.
import { trimWhitespaceAndNewlines } from "./swift-text";

export const MAX_HISTORY_ENTRIES = 50;

// Swift compares Strings by canonical equivalence, so "e" + U+0301 equals "é".
const sameText = (a: string | undefined, b: string | undefined): boolean =>
  a === b || (a !== undefined && b !== undefined && a.normalize("NFC") === b.normalize("NFC"));

export class CommandHistory {
  private list: string[];
  private position: number | null = null;
  private draft = "";

  constructor(entries: readonly string[] = []) {
    const clean: string[] = [];
    for (const entry of entries) {
      const trimmed = trimWhitespaceAndNewlines(entry);
      if (trimmed === "" || sameText(trimmed, clean[clean.length - 1])) continue;
      clean.push(trimmed);
    }
    this.list = clean.slice(0, MAX_HISTORY_ENTRIES);
  }

  get entries(): readonly string[] {
    return this.list;
  }

  /** null is the live draft, otherwise an index into entries. */
  get cursor(): number | null {
    return this.position;
  }

  /** Empty input and a repeat of the newest entry are ignored. Always resets navigation. */
  add(command: string): void {
    this.resetNavigation();
    const trimmed = trimWhitespaceAndNewlines(command);
    if (trimmed === "" || sameText(trimmed, this.list[0])) return;
    this.list.unshift(trimmed);
    if (this.list.length > MAX_HISTORY_ENTRIES) this.list.length = MAX_HISTORY_ENTRIES;
  }

  /** Up. `currentInput` is kept as the draft on the first step; null when nothing is older. */
  previous(currentInput: string): string | null {
    if (this.list.length === 0) return null;
    if (this.position !== null) {
      this.position = Math.min(this.position + 1, this.list.length - 1);
      return this.list[this.position] as string;
    }
    this.draft = currentInput;
    this.position = 0;
    return this.list[0] as string;
  }

  /** Down. Past the newest entry gives the draft back; null when already on the draft. */
  next(): string | null {
    if (this.position === null) return null;
    if (this.position === 0) {
      this.position = null;
      return this.draft;
    }
    this.position -= 1;
    return this.list[this.position] as string;
  }

  resetNavigation(): void {
    this.position = null;
    this.draft = "";
  }
}

/**
 * What UserDefaults is to the Mac store: one stored list and an epoch that every live store
 * reads. The real binding is a thin adapter over the Rust history commands (architecture
 * section 3.2); nothing is ever kept in webview storage.
 */
export interface HistoryStorage {
  readEntries(): string[] | null;
  writeEntries(entries: readonly string[]): void;
  removeEntries(): void;
  readEpoch(): number;
  writeEpoch(epoch: number): void;
}

export class MemoryHistoryStorage implements HistoryStorage {
  private entries: string[] | null = null;
  private epoch = 0;
  readEntries(): string[] | null {
    return this.entries === null ? null : [...this.entries];
  }
  writeEntries(entries: readonly string[]): void {
    this.entries = [...entries];
  }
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

/**
 * Persists history only while `persist` is on. Off removes the stored copy and drops the list,
 * and turning it on again starts empty, so nothing typed before or while it was off can be
 * written afterwards. Forgetting bumps the epoch; a store that sees a newer one drops its list
 * before its next read or write instead of writing it back.
 */
export class CommandHistoryStore {
  private current: CommandHistory;
  private epoch: number;
  private persistOn: boolean;

  constructor(
    private readonly storage: HistoryStorage,
    persist = true,
  ) {
    this.epoch = storage.readEpoch();
    this.persistOn = persist;
    const stored = persist ? storage.readEntries() : null;
    this.current = new CommandHistory(stored ?? []);
    if (!persist) storage.removeEntries();
  }

  /** Deletes the stored history and tells every live store to drop its copy. */
  static forget(storage: HistoryStorage): void {
    storage.removeEntries();
    storage.writeEpoch(storage.readEpoch() + 1);
  }

  get history(): CommandHistory {
    return this.current;
  }

  get persist(): boolean {
    return this.persistOn;
  }

  set persist(value: boolean) {
    if (value === this.persistOn) return;
    this.persistOn = value;
    CommandHistoryStore.forget(this.storage);
    this.epoch = this.storage.readEpoch();
    this.current = new CommandHistory();
  }

  add(command: string): void {
    this.dropIfForgotten();
    this.current.add(command);
    this.save();
  }

  previous(currentInput: string): string | null {
    this.dropIfForgotten();
    return this.current.previous(currentInput);
  }

  next(): string | null {
    this.dropIfForgotten();
    return this.current.next();
  }

  resetNavigation(): void {
    this.current.resetNavigation();
  }

  clear(): void {
    CommandHistoryStore.forget(this.storage);
    this.epoch = this.storage.readEpoch();
    this.current = new CommandHistory();
  }

  /** Call on the `history-forgotten` event so the list is gone before the next keystroke. */
  dropIfForgotten(): void {
    const latest = this.storage.readEpoch();
    if (latest === this.epoch) return;
    this.epoch = latest;
    this.current = new CommandHistory();
  }

  private save(): void {
    if (this.persistOn) this.storage.writeEntries(this.current.entries);
  }
}
