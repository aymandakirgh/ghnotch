import type { CSSProperties } from "react";
import { palette } from "../tokens";
import { ROUND } from "./constants";
import { breathAnimation, pulseAnimation } from "./keyframes";

export interface AiOrbProps {
  size: number;
  /** Chunks received so far: every new one restarts the pulse. */
  pulse: number;
  highContrast?: boolean;
  reduceMotion?: boolean;
  /** Breathing is for a running answer; a finished one sits still. */
  running: boolean;
}

/**
 * The orb of a running answer: the accent core with a soft halo, breathing while it runs and
 * pulsing once per streamed chunk. Reduced motion keeps it still.
 */
export function AiOrb({ size, pulse, highContrast = false, reduceMotion = false, running }: AiOrbProps) {
  const core = highContrast ? "CanvasText" : palette.accent.coreHex;
  const halo = highContrast ? "CanvasText" : palette.accent.hex;
  const still = reduceMotion;
  const outer: CSSProperties = {
    width: size,
    height: size,
    flex: "none",
    borderRadius: ROUND,
    background: core,
    boxShadow: highContrast ? "none" : `0 0 ${size}px ${halo}`,
    opacity: palette.level.orbGlowMax,
    animation: running && !still ? breathAnimation : "none",
  };
  return (
    <span data-part="ai-orb" aria-hidden="true" style={{ display: "block", flex: "none", width: size, height: size }}>
      <span key={pulse} style={{ ...outer, display: "block", animation: still ? "none" : pulse > 0 ? pulseAnimation : outer.animation }} />
    </span>
  );
}
