// The two Rust commands the bar needs (architecture section 3.2): `ai_stream(prompt, channel)`
// returning a stream id, and `ai_cancel(streamId)`. The real binding is a thin adapter over
// @tauri-apps/api in src/ipc.ts; the view-model only ever sees this interface.

/** What the Rust side sends down the channel; same shape as the Mac's stream cases. */
export type StreamEvent =
  | { type: "delta"; text: string }
  | { type: "done" }
  | { type: "error"; message: string };

export interface AiIpc {
  /** Starts a stream. Events may arrive before the promise resolves. */
  aiStream(prompt: string, onEvent: (event: StreamEvent) => void): Promise<string>;
  /** Aborts the Rust task, which closes the connection. Unknown ids are ignored. */
  aiCancel(streamId: string): Promise<void>;
}
