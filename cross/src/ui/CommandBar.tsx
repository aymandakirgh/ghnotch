import { useRef, useSyncExternalStore, type CSSProperties } from "react";
import type { CommandBarViewModel } from "../command";
import { palette, whiteAlpha } from "../tokens";
import { AIAnswer } from "./AIAnswer";
import { HINTS } from "./constants";
import { GearIcon, SearchIcon } from "./icons";
import { actionHit, bodyLineHeight, centerOffset, chip, controlRadius, fontStack, hairline, localResultLines, singleLine, spacing, symbolSize, typeScale } from "./spacing.provisional";

export interface CommandBarProps {
  /** Null until the history has been read from the shell. */
  vm: CommandBarViewModel | null;
  endpointSet: boolean;
  highContrast: boolean;
  reduceMotion: boolean;
  onOpenSettings: () => void;
}

const subscribeNothing = () => () => undefined;
const noSnapshot = (): null => null;

/**
 * Field, live local preview, hint chips and the AI answer. The field icon and the answer badge
 * share the 16 wide icon column, and the answer text starts at the field text (audit row 5).
 */
export function CommandBar({ vm, endpointSet, highContrast, reduceMotion, onOpenSettings }: CommandBarProps) {
  const state = useSyncExternalStore(vm?.subscribe ?? subscribeNothing, vm?.getSnapshot ?? noSnapshot, noSnapshot);
  const input = useRef<HTMLInputElement>(null);
  const ink = highContrast ? "CanvasText" : whiteAlpha(palette.level.textPrimary);
  const quiet = highContrast ? "CanvasText" : whiteAlpha(palette.level.textSecondary);
  const faint = highContrast ? "CanvasText" : whiteAlpha(palette.level.textTertiary);

  const lineBox = typeScale.body.size * bodyLineHeight;
  const field: CSSProperties = {
    display: "flex",
    alignItems: "center",
    gap: spacing.inline,
    padding: `${spacing.controlV}px ${spacing.controlH}px`,
    borderRadius: controlRadius,
    background: highContrast ? "transparent" : whiteAlpha(palette.level.fillControl),
    border: highContrast ? `${hairline}px solid ButtonText` : "none",
    color: ink,
    fontFamily: fontStack,
  };
  // The gear sits at the trailing end of the field. Its hit frame is taller than the line and wider
  // than the glyph: negative margins keep the field its height and put the glyph centre as far from the right edge as the search icon is from the left,
  // so the field's left and right insets match the island's (the DPI test measures them).
  const gear: CSSProperties = {
    width: actionHit,
    height: actionHit,
    flex: "none",
    marginBlock: -centerOffset(actionHit, lineBox),
    marginInlineEnd: -centerOffset(actionHit, spacing.iconColumn),
    padding: 0,
    border: highContrast ? `${hairline}px solid ButtonText` : "none",
    borderRadius: controlRadius,
    background: "transparent",
    color: quiet,
    display: "grid",
    placeItems: "center",
    cursor: "pointer",
  };
  const inputStyle: CSSProperties = {
    flex: 1,
    minWidth: 0,
    padding: 0,
    border: "none",
    outline: "none",
    background: "transparent",
    color: ink,
    fontFamily: fontStack,
    fontSize: typeScale.body.size,
    fontWeight: typeScale.body.weight,
    lineHeight: bodyLineHeight,
    caretColor: highContrast ? "CanvasText" : palette.accent.hex,
  };

  const local = state?.result?.handledLocally ? state.result : null;
  const phase = state?.phase.kind ?? "idle";
  const noEndpointNotice = phase === "idle" && !endpointSet && state?.result != null && !state.result.handledLocally;
  const showAnswer = state !== null && (phase === "cancelled" ? state.result !== null : phase !== "idle" || noEndpointNotice);
  const showHints = state !== null && state.input === "" && !showAnswer;

  return (
    <div data-part="command-bar" style={{ display: "flex", flexDirection: "column", gap: spacing.header }}>
      <div data-part="command-field" style={field} onMouseDown={(event) => {
        // A press on the field's padding or icon puts the caret in the input; the gear keeps its own.
        if (!(event.target instanceof HTMLInputElement) && !(event.target as Element).closest("button")) {
          event.preventDefault();
          input.current?.focus();
        }
      }}>
        <span style={{ width: spacing.iconColumn, flex: "none", display: "grid", placeItems: "center", color: quiet }}>
          <SearchIcon size={symbolSize.regular} />
        </span>
        <input
          ref={input}
          data-part="command-input"
          type="text"
          value={state?.input ?? ""}
          disabled={vm === null}
          placeholder="Ask or calculate"
          autoComplete="off"
          autoCorrect="off"
          spellCheck={false}
          aria-label="Command"
          style={inputStyle}
          onChange={(event) => vm?.setInput(event.target.value)}
          onKeyDown={(event) => {
            if (!vm || event.nativeEvent.isComposing) return;
            if (event.key === "ArrowUp") {
              event.preventDefault();
              vm.handle("up");
            } else if (event.key === "ArrowDown") {
              event.preventDefault();
              vm.handle("down");
            } else if (event.key === "Enter") {
              event.preventDefault();
              // As on the Mac: the question stays in the field and is selected, so the next
              // thing typed replaces it instead of continuing it.
              event.currentTarget.select();
              void vm.submit();
            }
          }}
        />
        <button
          type="button"
          data-part="open-settings-gear"
          aria-label="Settings"
          title="Settings"
          onClick={onOpenSettings}
          // Keep the caret in the field when the gear is pressed.
          onMouseDown={(event) => event.preventDefault()}
          style={gear}
        >
          <GearIcon size={symbolSize.regular} />
        </button>
      </div>

      {local ? (
        <div
          data-part="local-result"
          aria-live="polite"
          style={{
            paddingLeft: spacing.controlH + spacing.iconColumn + spacing.inline,
            paddingRight: spacing.controlH,
            fontFamily: fontStack,
            fontSize: typeScale.callout.size,
            lineHeight: bodyLineHeight,
            color: ink,
            display: "-webkit-box",
            WebkitBoxOrient: "vertical",
            WebkitLineClamp: localResultLines,
            overflow: "hidden",
            overflowWrap: "anywhere",
          }}
        >
          {local.output}
        </div>
      ) : null}

      {showAnswer && state && vm ? (
        <AIAnswer
          state={state}
          endpointSet={endpointSet}
          highContrast={highContrast}
          reduceMotion={reduceMotion}
          onStop={() => vm.cancelStream()}
          onOpenSettings={onOpenSettings}
        />
      ) : null}

      {showHints && vm ? (
        <div data-part="hints" style={{ display: "flex", flexWrap: "wrap", gap: spacing.inline }}>
          {HINTS.map((hint) => (
            <button
              key={hint}
              type="button"
              onClick={() => {
                vm.setInput(hint);
                input.current?.focus();
              }}
              style={{
                padding: `${chip.v}px ${chip.h}px`,
                border: highContrast ? `${hairline}px solid ButtonText` : "none",
                borderRadius: controlRadius,
                background: highContrast ? "transparent" : whiteAlpha(palette.level.fillSubtle),
                color: faint,
                fontFamily: fontStack,
                fontSize: typeScale.caption.size,
                fontWeight: typeScale.caption.weight,
                fontVariantNumeric: "tabular-nums",
                lineHeight: singleLine,
                cursor: "pointer",
              }}
            >
              {hint}
            </button>
          ))}
        </div>
      ) : null}
    </div>
  );
}
