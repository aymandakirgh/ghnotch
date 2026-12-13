import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties, type ReactNode } from "react";
import { styledChars, BOLD, CODE, ITALIC, LINK, type StyledChar } from "./answer-markup";
import type { CommandBarState } from "../command";
import { palette, whiteAlpha } from "../tokens";
import { COPIED_MS } from "./constants";
import { CheckIcon, CopyIcon, SparkleIcon, StopIcon, WarningIcon } from "./icons";
import { topFade, chunkAnimation, sweepAnimation, sweepGradient, sweepSize } from "./keyframes";
import { actionHit, answerWindow, bodyLineHeight, centerOffset, controlRadius, fadeEdge, fontStack, hairline, scale, spacing, symbolSize, typeScale } from "./spacing.provisional";

export interface AIAnswerProps {
  state: CommandBarState;
  /** False when no endpoint is set: the message then offers Settings. */
  endpointSet: boolean;
  highContrast: boolean;
  reduceMotion: boolean;
  onStop: () => void;
  onOpenSettings: () => void;
}

const lineBox = typeScale.body.size * bodyLineHeight;

function copyToClipboard(text: string): Promise<void> {
  if (navigator.clipboard?.writeText) return navigator.clipboard.writeText(text);
  // Older webviews and a window that is not focused refuse the async API.
  const area = document.createElement("textarea");
  area.value = text;
  area.style.position = "fixed";
  area.style.opacity = "0";
  document.body.append(area);
  area.select();
  const ok = document.execCommand("copy");
  area.remove();
  return ok ? Promise.resolve() : Promise.reject(new Error("copy refused"));
}

function styleOf(flags: number, highContrast: boolean): CSSProperties {
  const style: CSSProperties = {};
  if (flags & BOLD) style.fontWeight = typeScale.title.weight;
  if (flags & ITALIC) style.fontStyle = "italic";
  if (flags & CODE) {
    style.fontFamily = "ui-monospace, SFMono-Regular, Consolas, monospace";
    style.background = highContrast ? "transparent" : whiteAlpha(palette.level.fillControl);
    style.borderRadius = scale.xxs;
  }
  if (flags & LINK) style.textDecoration = "underline";
  return style;
}

/** Characters [from, to) as spans of equal style. */
function spans(chars: StyledChar[], from: number, to: number, highContrast: boolean, keyBase: string): ReactNode[] {
  const out: ReactNode[] = [];
  let start = from;
  while (start < to) {
    const flags = chars[start]?.flags ?? 0;
    let end = start + 1;
    while (end < to && chars[end]?.flags === flags) end += 1;
    const text = chars.slice(start, end).map((c) => c.ch).join("");
    out.push(flags === 0 ? text : <span key={`${keyBase}-${start}`} style={styleOf(flags, highContrast)}>{text}</span>);
    start = end;
  }
  return out;
}

/** The answer text; every chunk that arrived since the last render fades in as one layer. */
function AnswerText({ state, highContrast, fade }: { state: CommandBarState; highContrast: boolean; fade: boolean }) {
  const chars = styledChars(state.result?.output ?? "");
  const runs = fade && state.isStreaming ? state.runs.runs : [];
  const parts: ReactNode[] = [];
  let cursor = 0;
  for (const run of runs) {
    const start = Math.min(run.start, chars.length);
    const end = Math.min(run.end, chars.length);
    if (end <= start || start < cursor) continue;
    if (start > cursor) parts.push(...spans(chars, cursor, start, highContrast, `p${cursor}`));
    parts.push(
      <span key={`run-${run.index}`} style={{ animation: chunkAnimation }}>
        {spans(chars, start, end, highContrast, `r${run.index}`)}
      </span>,
    );
    cursor = end;
  }
  parts.push(...spans(chars, cursor, chars.length, highContrast, `t${cursor}`));
  return <>{parts}</>;
}

export function AIAnswer({ state, endpointSet, highContrast, reduceMotion, onStop, onOpenSettings }: AIAnswerProps) {
  const { phase } = state;
  const ink = highContrast ? "CanvasText" : whiteAlpha(palette.level.textPrimary);
  const quiet = highContrast ? "CanvasText" : whiteAlpha(palette.level.textSecondary);
  const accent = highContrast ? "CanvasText" : palette.accent.hex;
  const [copied, setCopied] = useState(false);
  const scroller = useRef<HTMLDivElement>(null);
  const [overflowing, setOverflowing] = useState(false);
  const [scrolled, setScrolled] = useState(false);

  useEffect(() => setCopied(false), [state.copyText]);
  useEffect(() => {
    if (!copied) return;
    const timer = setTimeout(() => setCopied(false), COPIED_MS);
    return () => clearTimeout(timer);
  }, [copied]);

  // Follow the newest line while it streams; measure after every change.
  useLayoutEffect(() => {
    const el = scroller.current;
    if (!el) return;
    if (state.isStreaming) el.scrollTop = el.scrollHeight;
    setOverflowing(el.scrollHeight > el.clientHeight);
    setScrolled(el.scrollTop > 0);
  }, [state.chunkCount, state.phase.kind, state.result?.output]);

  const failed = phase.kind === "error";
  const unconfigured = phase.kind === "idle" && !endpointSet && state.result !== null && !state.result.handledLocally;
  const message = state.result?.output ?? "";

  const row: CSSProperties = {
    display: "flex",
    alignItems: "flex-start",
    gap: spacing.inline,
    paddingLeft: spacing.controlH,
    fontFamily: fontStack,
    color: ink,
  };
  const badge: CSSProperties = {
    width: spacing.iconColumn,
    height: lineBox,
    flex: "none",
    display: "grid",
    placeItems: "center",
    color: failed || unconfigured ? quiet : accent,
  };
  const textStyle: CSSProperties = {
    fontSize: typeScale.body.size,
    fontWeight: typeScale.body.weight,
    lineHeight: bodyLineHeight,
    minWidth: 0,
    flex: 1,
    overflowWrap: "anywhere",
    whiteSpace: "pre-wrap",
  };
  const actions: CSSProperties = {
    display: "flex",
    alignItems: "center",
    gap: spacing.row,
    flex: "none",
    // The hit frame is taller than the first line: centre it on that line.
    marginTop: centerOffset(lineBox, actionHit),
    paddingRight: spacing.controlH - centerOffset(actionHit, symbolSize.small),
  };
  const mask = topFade(fadeEdge);
  const window_: CSSProperties = {
    ...textStyle,
    maxHeight: answerWindow,
    overflowY: "auto",
    scrollbarWidth: "none",
    ...(overflowing && scrolled ? { maskImage: mask, WebkitMaskImage: mask } : {}),
  };

  const button = (label: string, onClick: () => void, icon: ReactNode, name: string) => (
    <button
      type="button"
      aria-label={label}
      title={label}
      data-part={name}
      onClick={onClick}
      // Keep the caret in the field when a button is pressed.
      onMouseDown={(event) => event.preventDefault()}
      style={{
        width: actionHit,
        height: actionHit,
        padding: 0,
        border: highContrast ? `${hairline}px solid ButtonText` : "none",
        borderRadius: controlRadius,
        background: "transparent",
        color: quiet,
        display: "grid",
        placeItems: "center",
        cursor: "pointer",
      }}
    >
      {icon}
    </button>
  );

  const stop = state.isBusy ? button("Stop", onStop, <StopIcon size={symbolSize.small} />, "answer-stop") : null;
  const copy =
    state.copyText !== "" && !state.isThinking
      ? button(
          copied ? "Copied" : "Copy answer",
          () => void copyToClipboard(state.copyText).then(() => setCopied(true)).catch(() => undefined),
          copied ? <CheckIcon size={symbolSize.small} /> : <CopyIcon size={symbolSize.small} />,
          "answer-copy",
        )
      : null;

  if (failed || unconfigured) {
    return (
      <div data-part="answer-error" role="alert" style={row}>
        <span style={badge}><WarningIcon size={symbolSize.small} /></span>
        <div style={{ ...textStyle, color: quiet }}>
          {message}
          <div style={{ marginTop: spacing.row }}>
            <button
              type="button"
              data-part="open-settings"
              onClick={onOpenSettings}
              onMouseDown={(event) => event.preventDefault()}
              style={{
                padding: 0,
                border: "none",
                background: "transparent",
                color: accent,
                fontFamily: fontStack,
                fontSize: typeScale.callout.size,
                textDecoration: "underline",
                cursor: "pointer",
              }}
            >
              Open Settings
            </button>
          </div>
        </div>
      </div>
    );
  }

  return (
    <div data-part="answer" style={row}>
      <span style={badge}><SparkleIcon size={symbolSize.small} /></span>
      {state.isThinking ? (
        <div
          data-part="thinking"
          style={{
            ...textStyle,
            fontSize: typeScale.callout.size,
            color: "transparent",
            backgroundImage: highContrast ? "none" : sweepGradient(whiteAlpha(palette.level.textSecondary), whiteAlpha(palette.level.accentSweep)),
            backgroundSize: sweepSize,
            WebkitBackgroundClip: "text",
            backgroundClip: "text",
            animation: reduceMotion ? "none" : sweepAnimation,
            ...(highContrast || reduceMotion ? { color: quiet, backgroundImage: "none" } : {}),
          }}
        >
          Thinking
        </div>
      ) : (
        <div ref={scroller} data-part="answer-text" tabIndex={-1} onScroll={(event) => setScrolled(event.currentTarget.scrollTop > 0)} style={window_}>
          <AnswerText state={state} highContrast={highContrast} fade={!reduceMotion} />
        </div>
      )}
      <div data-part="answer-actions" style={actions}>
        {stop}
        {copy}
      </div>
    </div>
  );
}
