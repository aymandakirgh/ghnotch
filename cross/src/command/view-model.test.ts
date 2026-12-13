import { beforeEach, describe, expect, it } from "vitest";
import { FakeAiIpc } from "../ai/fake-ipc";
import { CommandHistoryStore, MemoryHistoryStorage } from "./history";
import { CommandParser, NO_LOCAL_HANDLER } from "./parser";
import {
  CommandBarViewModel,
  EMPTY_RESPONSE_MESSAGE,
  type CommandBarSettings,
} from "./view-model";

let ipc: FakeAiIpc;
let storage: MemoryHistoryStorage;
let settings: CommandBarSettings;
let time: number;
let vm: CommandBarViewModel;

const flush = () => new Promise<void>((resolve) => setTimeout(resolve, 0));
const state = () => vm.getSnapshot();

function type(text: string) {
  vm.setInput(text);
}

beforeEach(() => {
  ipc = new FakeAiIpc();
  storage = new MemoryHistoryStorage();
  settings = { persistHistory: true, canDispatchRemotely: true };
  time = 100;
  vm = new CommandBarViewModel({
    parser: new CommandParser(),
    history: new CommandHistoryStore(storage, true),
    ipc,
    settings: () => settings,
    clock: () => time,
  });
});

describe("live preview", () => {
  it("shows a local result while typing and clears it for other input", () => {
    type("2 + 2");
    expect(state().result).toEqual({ output: "4", handledLocally: true });
    type("tell me a story");
    expect(state().result).toBeNull();
    type("   ");
    expect(state().result).toBeNull();
  });

  it("never reaches the network", async () => {
    type("tell me a story");
    await flush();
    expect(ipc.prompts).toEqual([]);
  });

  it("notifies subscribers and hands out a fresh snapshot per change", () => {
    let calls = 0;
    const off = vm.subscribe(() => (calls += 1));
    const before = state();
    type("1+1");
    expect(calls).toBeGreaterThan(0);
    expect(state()).not.toBe(before);
    expect(state()).toBe(state());
    off();
  });
});

describe("submit routing", () => {
  it("answers local commands without the endpoint and records them", async () => {
    type("upper hi");
    await vm.submit();
    expect(state().result).toEqual({ output: "HI", handledLocally: true });
    expect(state().copyText).toBe("HI");
    expect(ipc.prompts).toEqual([]);
    expect(storage.readEntries()).toEqual(["upper hi"]);
  });

  it("keeps the hint when no endpoint is configured", async () => {
    settings.canDispatchRemotely = false;
    type("what is rust");
    await vm.submit();
    expect(state().result).toEqual({ output: NO_LOCAL_HANDLER, handledLocally: false });
    expect(state().copyText).toBe("");
    expect(ipc.prompts).toEqual([]);
  });

  it("ignores empty input", async () => {
    type("  ");
    await vm.submit();
    expect(storage.readEntries()).toBeNull();
    expect(state().phase.kind).toBe("idle");
  });

  it("sends everything else to the endpoint", async () => {
    type("what is rust");
    const done = vm.submit();
    await flush();
    expect(ipc.prompts).toEqual(["what is rust"]);
    expect(state().phase.kind).toBe("thinking");
    expect(state().isBusy).toBe(true);
    ipc.delta("Rust is");
    ipc.done();
    await done;
  });
});

describe("streaming answer", () => {
  it("goes thinking, streaming, done and records a run per chunk", async () => {
    type("what is rust");
    const done = vm.submit();
    await flush();
    expect(state().isThinking).toBe(true);
    expect(state().result).toBeNull();

    time = 101;
    ipc.delta("Rust is **a");
    expect(state().phase.kind).toBe("streaming");
    expect(state().chunkCount).toBe(1);
    time = 102;
    ipc.delta("** language");
    expect(state().result).toEqual({ output: "Rust is **a** language", handledLocally: false });
    expect(state().runs.runs.map((r) => [r.start, r.end, r.arrival])).toEqual([
      [0, 11, 101],
      [11, 18, 102],
    ]);
    expect(state().isBusy).toBe(true);
    expect(state().hasAnswer).toBe(false);

    ipc.done();
    await done;
    expect(state().phase.kind).toBe("done");
    expect(state().hasAnswer).toBe(true);
    expect(state().answerFirstLine).toBe("Rust is a language");
    expect(state().copyText).toBe("Rust is **a** language");
    expect(state().isBusy).toBe(false);
  });

  it("a late chunk is not fading in before it arrives", async () => {
    type("hi there");
    const done = vm.submit();
    await flush();
    time = 10;
    ipc.delta("abc");
    ipc.done();
    await done;
    expect(state().runs.live(9.9, 0.4, 3)).toEqual([]);
    expect(state().runs.live(10.1, 0.4, 3)).toHaveLength(1);
  });

  it("maps a stream error to the error phase with its message", async () => {
    type("hi there");
    const done = vm.submit();
    await flush();
    ipc.delta("par");
    ipc.fail("The server returned HTTP 429.");
    await done;
    expect(state().phase).toEqual({ kind: "error", message: "The server returned HTTP 429." });
    expect(state().result?.output).toBe("The server returned HTTP 429.");
    expect(state().copyText).toBe("");
    expect(state().hasAnswer).toBe(false);
  });

  it("treats done with nothing received as an error", async () => {
    type("hi there");
    const done = vm.submit();
    await flush();
    ipc.done();
    await done;
    expect(state().phase).toEqual({ kind: "error", message: EMPTY_RESPONSE_MESSAGE });
  });

  it("reports a stream that could not start", async () => {
    ipc.failStart = new Error("ipc down");
    type("hi there");
    await vm.submit();
    expect(state().phase).toEqual({ kind: "error", message: "ipc down" });
    expect(state().isBusy).toBe(false);
  });

  it("a second submit replaces the first answer", async () => {
    type("first question");
    const first = vm.submit();
    await flush();
    ipc.delta("old");
    const firstId = ipc.lastId;
    type("second question");
    const second = vm.submit();
    await flush();
    expect(ipc.cancelled).toEqual([firstId]);
    ipc.delta("stale", firstId);
    ipc.delta("new");
    ipc.done();
    await Promise.all([first, second]);
    expect(state().result?.output).toBe("new");
    expect(state().chunkCount).toBe(1);
  });
});

describe("Esc", () => {
  it("first Esc stops the answer and keeps the text, second Esc closes", async () => {
    type("what is rust");
    const done = vm.submit();
    await flush();
    ipc.delta("Rust is");
    const id = ipc.lastId;

    expect(vm.handle("escape")).toBe("cancelStream");
    await done;
    expect(ipc.cancelled).toEqual([id]);
    expect(state().phase.kind).toBe("cancelled");
    expect(state().result?.output).toBe("Rust is");
    expect(state().copyText).toBe("Rust is");
    expect(state().isBusy).toBe(false);

    ipc.delta("ignored", id);
    expect(state().result?.output).toBe("Rust is");

    expect(vm.handle("escape")).toBe("collapse");
    vm.collapse();
    expect(state().input).toBe("");
    expect(state().result).toBeNull();
    expect(state().phase.kind).toBe("idle");
  });

  it("stopping while thinking leaves no answer", async () => {
    type("what is rust");
    const done = vm.submit();
    await flush();
    vm.handle("escape");
    await done;
    expect(state().phase.kind).toBe("cancelled");
    expect(state().result).toBeNull();
  });

  it("stopping before the stream id is known still aborts it on the Rust side", async () => {
    type("what is rust");
    const done = vm.submit();
    vm.handle("escape"); // aiStream has not resolved yet
    await done;
    await flush();
    expect(ipc.cancelled).toEqual([ipc.lastId]);
    expect(state().phase.kind).toBe("cancelled");
  });

  it("collapse does nothing while an answer is on its way", async () => {
    type("what is rust");
    const done = vm.submit();
    await flush();
    vm.collapse();
    expect(state().input).toBe("what is rust");
    expect(state().isBusy).toBe(true);
    expect(state().shouldStayOpen).toBe(false);
    ipc.delta("x");
    ipc.done();
    await done;
  });

  it("reset drops a late answer", async () => {
    type("what is rust");
    const done = vm.submit();
    await flush();
    vm.reset();
    await done;
    ipc.delta("late");
    expect(state().result).toBeNull();
    expect(state().phase.kind).toBe("idle");
  });
});

describe("history navigation", () => {
  async function submitLocal(text: string) {
    type(text);
    await vm.submit();
  }

  it("Up and Down walk the entries and give the draft back", async () => {
    await submitLocal("1+1");
    await submitLocal("2+2");
    type("draft");
    expect(vm.handle("up")).toBe("historyPrevious");
    expect(state().input).toBe("2+2");
    vm.handle("up");
    expect(state().input).toBe("1+1");
    vm.handle("up");
    expect(state().input).toBe("1+1");
    vm.handle("down");
    expect(state().input).toBe("2+2");
    vm.handle("down");
    expect(state().input).toBe("draft");
    vm.handle("down");
    expect(state().input).toBe("draft");
  });

  it("skips blanks and consecutive duplicates", async () => {
    await submitLocal("1+1");
    await submitLocal("1+1");
    await submitLocal("  ");
    vm.handle("up");
    vm.handle("up");
    expect(state().input).toBe("1+1");
    vm.handle("down");
    expect(state().input).toBe("  "); // the blank draft, kept as typed
  });

  it("keeps 50 entries", async () => {
    for (let i = 0; i < 60; i += 1) await submitLocal(`${i}+1`);
    expect(storage.readEntries()).toHaveLength(50);
  });
});

describe("history privacy through the bar", () => {
  async function submitLocal(text: string) {
    type(text);
    await vm.submit();
  }

  it("persists only while the toggle is on", async () => {
    await submitLocal("1+1");
    expect(storage.readEntries()).toEqual(["1+1"]);
    settings.persistHistory = false;
    await submitLocal("2+2");
    expect(storage.readEntries()).toBeNull();
    await submitLocal("3+3");
    expect(storage.readEntries()).toBeNull();
  });

  it("off then on with no submit in between does not resurrect entries", async () => {
    await submitLocal("7+7");
    settings.persistHistory = false;
    await submitLocal("2+2"); // the toggle is read on submit: forgets, keeps this one in memory
    settings.persistHistory = true;
    await submitLocal("3+3"); // forgets again, starts empty
    expect(storage.readEntries()).toEqual(["3+3"]);
    vm.reset();
    vm.handle("up");
    expect(state().input).toBe("3+3");
    vm.handle("up");
    expect(state().input).toBe("3+3");
  });

  it("forgetting from Settings empties the bar on the event", async () => {
    await submitLocal("1+1");
    const settingsWindow = new CommandHistoryStore(storage, true);
    settingsWindow.clear();
    vm.historyForgotten();
    vm.reset();
    vm.handle("up");
    expect(state().input).toBe("");
    await submitLocal("5+5");
    expect(storage.readEntries()).toEqual(["5+5"]);
  });
});
