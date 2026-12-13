// Port of CommandBarViewModel.swift as a framework-free store (subscribe + getSnapshot, so a
// React component can use useSyncExternalStore). Local commands resolve at once on the device;
// anything else streams from the AI endpoint through the injected AiIpc.
import { firstLine, renderedLength } from "../ai/answer-text";
import { ChunkRuns } from "../ai/chunk-runs";
import type { AiIpc, StreamEvent } from "../ai/ipc";
import type { CommandHistoryStore } from "./history";
import { type CommandBarKey, type CommandBarKeyAction, keyAction } from "./key-logic";
import type { CommandParser, CommandResult } from "./parser";
import { trimWhitespaceAndNewlines } from "./swift-text";

/** Lifecycle of a streamed answer. `cancelled` keeps what had arrived (the Mac went to idle). */
export type StreamPhase =
  | { kind: "idle" }
  | { kind: "thinking" }
  | { kind: "streaming" }
  | { kind: "done" }
  | { kind: "error"; message: string }
  | { kind: "cancelled" };

export const EMPTY_RESPONSE_MESSAGE = "The model returned an empty response.";

export interface CommandBarSettings {
  persistHistory: boolean;
  /** An endpoint is configured, so unmatched input may be sent to it. */
  canDispatchRemotely: boolean;
}

export interface CommandBarDeps {
  parser: CommandParser;
  history: CommandHistoryStore;
  ipc: AiIpc;
  /** Read on every submit, so a toggle in Settings applies without rebuilding the bar. */
  settings: () => CommandBarSettings;
  /** Seconds, monotonic; stamps each chunk for the fade. */
  clock: () => number;
}

export interface CommandBarState {
  input: string;
  result: CommandResult | null;
  phase: StreamPhase;
  /** Chunks received for the current answer; the island orb pulses on every change. */
  chunkCount: number;
  runs: ChunkRuns;
  isThinking: boolean;
  isStreaming: boolean;
  isBusy: boolean;
  hasAnswer: boolean;
  answerFirstLine: string;
  /** What the copy button puts on the clipboard; empty when there is nothing worth copying. */
  copyText: string;
  shouldStayOpen: boolean;
}

export class CommandBarViewModel {
  private input = "";
  private result: CommandResult | null = null;
  private phase: StreamPhase = { kind: "idle" };
  private chunkCount = 0;
  private runs = new ChunkRuns();

  private snapshot: CommandBarState | null = null;
  private readonly listeners = new Set<() => void>();
  /** Bumped on every dispatch, cancel and reset: a late event of an older one is dropped. */
  private generation = 0;
  private streamId: string | null = null;
  private settle: (() => void) | null = null;

  constructor(private readonly deps: CommandBarDeps) {}

  subscribe = (listener: () => void): (() => void) => {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  };

  getSnapshot = (): CommandBarState => {
    this.snapshot ??= this.buildSnapshot();
    return this.snapshot;
  };

  /** Typing: the text changes and the on-device preview follows. */
  setInput(text: string): void {
    this.input = text;
    this.previewLocal();
    this.changed();
  }

  /**
   * Parse and resolve the input. Resolves when a remote answer has finished, failed or been
   * stopped; local results resolve at once.
   */
  async submit(): Promise<void> {
    const local = this.deps.parser.parse(this.input);
    if (local === null) return;
    const history = this.deps.history;
    history.persist = this.deps.settings().persistHistory;
    history.add(this.input);
    if (local.handledLocally || !this.deps.settings().canDispatchRemotely) {
      // Without an endpoint the parser's "add an AI endpoint" hint is the answer.
      this.result = local;
      this.changed();
      return;
    }
    await this.dispatchRemote(this.input);
  }

  /**
   * Live preview while typing: local commands show their result, anything else clears the
   * stale one. Never touches the network; that needs an explicit submit.
   */
  previewLocal(): void {
    if (this.phase.kind === "thinking") return;
    if (trimWhitespaceAndNewlines(this.input) === "") {
      this.result = null;
      this.changed();
      return;
    }
    const local = this.deps.parser.parse(this.input);
    this.result = local?.handledLocally ? local : null;
    this.changed();
  }

  /** Clear input and result, and invalidate any answer in flight so a late one is dropped. */
  reset(): void {
    this.stopStream(false);
    this.deps.history.resetNavigation();
    this.input = "";
    this.result = null;
    this.phase = { kind: "idle" };
    this.clearAnswer();
    this.changed();
  }

  /** The panel closed. Stays as it is while an answer is on its way (the island shows it). */
  collapse(): void {
    if (this.isBusy()) return;
    this.reset();
  }

  /** Key rules: history and Esc-to-stop act here, `collapse` is left to the caller. */
  handle(key: CommandBarKey): CommandBarKeyAction {
    const action = keyAction(key, this.isBusy());
    if (action === "historyPrevious") this.historyPrevious();
    else if (action === "historyNext") this.historyNext();
    else if (action === "cancelStream") this.cancelStream();
    return action;
  }

  /** Esc while busy: stop the answer, keep what already arrived. */
  cancelStream(): void {
    if (!this.isBusy()) return;
    this.stopStream(true);
    this.changed();
  }

  historyPrevious(): void {
    const text = this.deps.history.previous(this.input);
    if (text !== null) this.setInput(text);
  }

  historyNext(): void {
    const text = this.deps.history.next();
    if (text !== null) this.setInput(text);
  }

  /** The Rust side emitted `history-forgotten`: drop the list before the next keystroke. */
  historyForgotten(): void {
    this.deps.history.dropIfForgotten();
    this.deps.history.resetNavigation();
  }

  // MARK: remote

  private async dispatchRemote(prompt: string): Promise<void> {
    this.stopStream(false);
    const mine = ++this.generation;
    this.phase = { kind: "thinking" };
    this.result = null;
    this.clearAnswer();
    this.changed();

    let text = "";
    const finished = new Promise<void>((resolve) => {
      this.settle = resolve;
    });
    const onEvent = (event: StreamEvent): void => {
      if (mine !== this.generation) return;
      if (event.type === "delta") {
        text += event.text;
        this.receive(text);
      } else if (event.type === "done") {
        if (text === "") this.fail(EMPTY_RESPONSE_MESSAGE);
        else this.phase = { kind: "done" };
        this.endStream();
      } else {
        this.fail(event.message);
        this.endStream();
      }
      this.changed();
    };

    let id: string;
    try {
      id = await this.deps.ipc.aiStream(prompt, onEvent);
    } catch (error) {
      if (mine !== this.generation) return;
      this.fail(error instanceof Error ? error.message : String(error));
      this.endStream();
      this.changed();
      return;
    }
    if (mine !== this.generation) {
      // Stopped before the id was known: the stream is running on the Rust side.
      await this.deps.ipc.aiCancel(id);
      return;
    }
    if (this.isBusy()) this.streamId = id;
    await finished;
  }

  private receive(text: string): void {
    this.runs.record(renderedLength(text), this.deps.clock());
    this.chunkCount += 1;
    this.phase = { kind: "streaming" };
    this.result = { output: text, handledLocally: false };
  }

  private fail(message: string): void {
    this.phase = { kind: "error", message };
    this.result = { output: message, handledLocally: false };
  }

  /** The stream is over (done or error): nothing left to cancel. */
  private endStream(): void {
    this.streamId = null;
    this.settle?.();
    this.settle = null;
  }

  /** Invalidate the running stream and ask Rust to abort it. */
  private stopStream(markCancelled: boolean): void {
    this.generation += 1;
    const id = this.streamId;
    this.streamId = null;
    if (id !== null) void this.deps.ipc.aiCancel(id);
    this.settle?.();
    this.settle = null;
    if (markCancelled && this.isBusy()) this.phase = { kind: "cancelled" };
  }

  private clearAnswer(): void {
    this.chunkCount = 0;
    this.runs = new ChunkRuns();
  }

  private isBusy(): boolean {
    return this.phase.kind === "thinking" || this.phase.kind === "streaming";
  }

  private changed(): void {
    this.snapshot = null;
    for (const listener of [...this.listeners]) listener();
  }

  private buildSnapshot(): CommandBarState {
    const { phase, result } = this;
    const output = result?.output ?? "";
    const busy = this.isBusy();
    const remoteText =
      result !== null && !result.handledLocally && phase.kind !== "idle" && phase.kind !== "error";
    return {
      input: this.input,
      result,
      phase,
      chunkCount: this.chunkCount,
      runs: this.runs,
      isThinking: phase.kind === "thinking",
      isStreaming: phase.kind === "streaming",
      isBusy: busy,
      hasAnswer: phase.kind === "done" && output !== "",
      answerFirstLine: firstLine(output),
      copyText: result?.handledLocally || remoteText ? output : "",
      shouldStayOpen: !busy && (this.input !== "" || result !== null),
    };
  }
}
