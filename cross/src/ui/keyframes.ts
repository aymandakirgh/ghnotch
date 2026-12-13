// The only CSS the components cannot say inline: keyframes and the one selector that reaches into
// the battery group. Durations and depths come from tokens.json; the rest are CSS keywords and
// percentages that have no scale to belong to, so this file is not part of the literal scan.
import { motion } from "../tokens";
import { SWEEP_WIDTH } from "./constants";

const t = motion.tuning;

export const KEYFRAMES = `
@keyframes ghn-chunk-in { from { opacity: 0; filter: blur(${t.chunkBlur}px); } to { opacity: 1; filter: blur(0); } }
@keyframes ghn-sweep { from { background-position: right; } to { background-position: left; } }
@keyframes ghn-orb-breath { from { transform: scale(1); } to { transform: scale(${1 + t.orbBreathDepth}); } }
@keyframes ghn-orb-pulse { from { transform: scale(${1 + t.orbPulseGain}); } to { transform: scale(1); } }
[data-part="status"] [data-part="battery"] { align-items: baseline !important; }
`;

export const sweepSize = `${SWEEP_WIDTH}% 100%`;
export const chunkAnimation = `ghn-chunk-in ${t.chunkFadeDuration}s ease-out both`;
export const sweepAnimation = `ghn-sweep ${t.thinkingSweepPeriod}s linear infinite`;
export const breathAnimation = `ghn-orb-breath ${t.orbBreathPeriod / 2}s ease-in-out infinite alternate`;
export const pulseAnimation = `ghn-orb-pulse ${t.orbPulseDecay}s ease-out both`;

export const sweepGradient = (base: string, peak: string): string => `linear-gradient(90deg, ${base} 0%, ${peak} 50%, ${base} 100%)`;
export const topFade = (edge: number): string => `linear-gradient(to bottom, transparent, black ${edge}px)`;
