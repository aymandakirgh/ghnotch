import type { AiIpc, StreamEvent } from "./ipc";

/** In-memory AiIpc for tests: the test pushes events, nothing touches a network. */
export class FakeAiIpc implements AiIpc {
  readonly prompts: string[] = [];
  readonly cancelled: string[] = [];
  /** When set, aiStream rejects with it (the command itself failed to start). */
  failStart: Error | null = null;
  private readonly sinks = new Map<string, (event: StreamEvent) => void>();
  private counter = 0;

  async aiStream(prompt: string, onEvent: (event: StreamEvent) => void): Promise<string> {
    if (this.failStart) throw this.failStart;
    this.prompts.push(prompt);
    const id = `stream-${++this.counter}`;
    this.sinks.set(id, onEvent);
    return id;
  }

  async aiCancel(streamId: string): Promise<void> {
    this.cancelled.push(streamId);
    // Like abort on the tokio task: nothing is delivered after it.
    this.sinks.delete(streamId);
  }

  /** The newest stream id, or throws when nothing started. */
  get lastId(): string {
    if (this.counter === 0) throw new Error("no stream started");
    return `stream-${this.counter}`;
  }

  emit(event: StreamEvent, id: string = this.lastId): void {
    this.sinks.get(id)?.(event);
  }

  delta(text: string, id?: string): void {
    this.emit({ type: "delta", text }, id);
  }

  done(id?: string): void {
    this.emit({ type: "done" }, id);
  }

  fail(message: string, id?: string): void {
    this.emit({ type: "error", message }, id);
  }
}
