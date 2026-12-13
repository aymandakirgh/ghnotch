import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import {
  CommandHistory,
  CommandHistoryStore,
  MAX_HISTORY_ENTRIES,
  MemoryHistoryStorage,
} from "./history";

interface Step {
  op: string;
  store?: string | null;
  value?: string | boolean | null;
  input?: string;
  persist?: boolean;
  result: string | null;
  entries?: string[];
  cursor?: number | null;
  stored?: string[] | null;
}
const fixture = JSON.parse(
  readFileSync(new URL("../../fixtures/history.json", import.meta.url), "utf8"),
) as {
  maxEntries: number;
  cases: { name: string; initialEntries: string[]; steps: Step[] }[];
  privacy: { name: string; steps: Step[] }[];
};

describe("CommandHistory on the Swift fixture", () => {
  it("cap matches", () => {
    expect(MAX_HISTORY_ENTRIES).toBe(fixture.maxEntries);
  });
  it.each(fixture.cases.map((c) => [c.name, c] as const))("%s", (_name, c) => {
    const history = new CommandHistory(c.initialEntries);
    for (const step of c.steps) {
      let result: string | null = null;
      if (step.op === "add") history.add(String(step.value ?? ""));
      else if (step.op === "previous") result = history.previous(String(step.value ?? ""));
      else if (step.op === "next") result = history.next();
      else if (step.op === "reset") history.resetNavigation();
      else expect(step.op).toBe("init");
      expect(result, `${step.op} result`).toBe(step.result ?? null);
      expect([...history.entries], `${step.op} entries`).toEqual(step.entries);
      expect(history.cursor, `${step.op} cursor`).toBe(step.cursor);
    }
  });
});

describe("CommandHistoryStore privacy sequences from the Swift fixture", () => {
  it.each(fixture.privacy.map((c) => [c.name, c] as const))("%s", (_name, c) => {
    const storage = new MemoryHistoryStorage();
    const stores = new Map<string, CommandHistoryStore>();
    const store = (name: string | null | undefined) => {
      const found = name ? stores.get(name) : undefined;
      if (!found) throw new Error(`no store ${name}`);
      return found;
    };
    for (const step of c.steps) {
      let result: string | null = null;
      switch (step.op) {
        case "open":
          stores.set(step.store as string, new CommandHistoryStore(storage, step.persist ?? true));
          break;
        case "add":
          store(step.store).add(String(step.value));
          break;
        case "previous":
          result = store(step.store).previous(step.input ?? "");
          break;
        case "next":
          result = store(step.store).next();
          break;
        case "setPersist":
          store(step.store).persist = step.value as boolean;
          break;
        case "clear":
          store(step.store).clear();
          break;
        case "forget":
          CommandHistoryStore.forget(storage);
          break;
        default:
          throw new Error(`unknown op ${step.op}`);
      }
      expect(result, `${step.op} result`).toBe(step.result);
      if (step.store) {
        expect([...store(step.store).history.entries], `${step.op} entries`).toEqual(step.entries);
      }
      expect(storage.readEntries(), `${step.op} stored`).toEqual(step.stored);
    }
  });
});

describe("history privacy beyond the fixture", () => {
  it("off then on with no submit in between does not bring old entries back", () => {
    const storage = new MemoryHistoryStorage();
    const bar = new CommandHistoryStore(storage, true);
    bar.add("2+2");
    bar.add("my bank pin is 1234");
    bar.persist = false;
    expect(storage.readEntries()).toBeNull();
    bar.persist = true;
    expect(bar.history.entries).toEqual([]);
    expect(storage.readEntries()).toBeNull();
    expect(new CommandHistoryStore(storage, true).history.entries).toEqual([]);
    expect(bar.previous("")).toBeNull();
  });

  it("turning it off reaches another live instance before its next write", () => {
    const storage = new MemoryHistoryStorage();
    const bar = new CommandHistoryStore(storage, true);
    const settings = new CommandHistoryStore(storage, true);
    bar.add("secret");
    settings.persist = false;
    // bar was never told: its own list still holds the secret until it looks at the epoch.
    expect(bar.history.entries).toEqual(["secret"]);
    bar.dropIfForgotten();
    expect(bar.history.entries).toEqual([]);
    bar.persist = true; // the toggle read from settings on the next submit
    bar.add("after");
    expect(storage.readEntries()).toEqual(["after"]);
  });

  it("an instance that never got the event still cannot write the old list back", () => {
    const storage = new MemoryHistoryStorage();
    const bar = new CommandHistoryStore(storage, true);
    const settings = new CommandHistoryStore(storage, true);
    bar.add("secret");
    settings.persist = false;
    settings.persist = true;
    bar.add("fresh");
    expect(storage.readEntries()).toEqual(["fresh"]);
  });

  it("nothing is written while off, memory still navigates", () => {
    const storage = new MemoryHistoryStorage();
    const bar = new CommandHistoryStore(storage, false);
    bar.add("one");
    bar.add("two");
    expect(storage.readEntries()).toBeNull();
    expect(bar.previous("draft")).toBe("two");
    expect(bar.previous("ignored")).toBe("one");
    expect(bar.previous("ignored")).toBe("one");
    expect(bar.next()).toBe("two");
    expect(bar.next()).toBe("draft");
    expect(bar.next()).toBeNull();
  });

  it("skips blanks and duplicates and keeps 50", () => {
    const history = new CommandHistory();
    history.add("  ");
    history.add("a");
    history.add(" a ");
    expect(history.entries).toEqual(["a"]);
    for (let i = 0; i < 80; i += 1) history.add(`c${i}`);
    expect(history.entries).toHaveLength(50);
    expect(history.entries[0]).toBe("c79");
  });
});
