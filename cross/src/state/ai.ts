// Port of AIActivityLogic.swift and CommandBarKeyLogic.swift (pure parts).
import { AI_ANSWER_PEEK_SECONDS } from "./constants";
import type { PeekContent } from "./types";

export type AIActivityPhase = "idle" | "running" | "finished" | "failed";
export type AIActivityEffect = "activate" | "complete" | "deactivate";
export type StreamPhase = "idle" | "thinking" | "streaming" | "done" | "error";

/** Second line of the answer peek, under the answer's first line. */
export const AI_PEEK_CAPTION = "Answer ready";

/** The resting activity an answer in flight owns. */
export const AI_ACTIVITY_ID = "ai";

const AI_PEEK_PREFIX = "ai:";

export function aiPhase(stream: StreamPhase): AIActivityPhase {
  switch (stream) {
    case "idle":
      return "idle";
    case "thinking":
    case "streaming":
      return "running";
    case "done":
      return "finished";
    case "error":
      return "failed";
  }
}

/** Thinking turning into streaming is one running answer, so it changes nothing. */
export function aiEffects(old: AIActivityPhase, next: AIActivityPhase, hasAnswer: boolean): AIActivityEffect[] {
  if (next === "running") return old === "running" ? [] : ["activate"];
  if (old === "running" && next === "finished") return hasAnswer ? ["complete"] : ["deactivate"];
  if (old === "running" && (next === "idle" || next === "failed")) return ["deactivate"];
  return [];
}

/** An answer in flight wins over music; music comes back the moment the answer is done. */
export function restingActivity(ai: boolean, base: string | null): string | null {
  return ai ? AI_ACTIVITY_ID : base;
}

/** The finished-answer peek. The token keys timer restarts. */
export function aiAnswerPeek(token: number): PeekContent {
  return { id: AI_PEEK_PREFIX + String(token), duration: AI_ANSWER_PEEK_SECONDS };
}

export const isAIAnswerPeek = (id: string): boolean => id.startsWith(AI_PEEK_PREFIX);

export type CommandBarKey = "up" | "down" | "escape";
export type CommandBarKeyAction = "historyPrevious" | "historyNext" | "cancelStream" | "collapse";

/** Esc stops a running answer first; only with nothing running does it close the panel. */
export function commandBarKeyAction(key: CommandBarKey, isBusy: boolean): CommandBarKeyAction {
  switch (key) {
    case "up":
      return "historyPrevious";
    case "down":
      return "historyNext";
    case "escape":
      return isBusy ? "cancelStream" : "collapse";
  }
}

export interface CommandBarStatus {
  phase: StreamPhase;
  hasInput: boolean;
  hasResult: boolean;
}

export const isBusy = (phase: StreamPhase): boolean => phase === "thinking" || phase === "streaming";

/** No pin while thinking or streaming: leaving then collapses the panel onto the island. */
export const shouldStayOpen = (status: CommandBarStatus): boolean =>
  !isBusy(status.phase) && (status.hasInput || status.hasResult);
