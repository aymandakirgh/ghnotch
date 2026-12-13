// Port of NowPlayingVisualizer + VisualizerLogic. The bars are NOT audio-reactive: there is no
// audio tap behind them. They move while something plays and settle to zero when it stops.
import {
  BAR_ATTACK,
  BAR_RELEASE,
  BAR_SETTLED,
  VIS_FAST_BASE as FAST_BASE,
  VIS_FAST_STEP as FAST_STEP,
  VIS_FLOOR as FLOOR,
  VIS_PHASE_STEP as PHASE_STEP,
  VIS_RANGE as RANGE,
  VIS_SLOW_BASE as SLOW_BASE,
  VIS_SLOW_DEPTH as SLOW_DEPTH,
  VIS_SLOW_MEAN as SLOW_MEAN,
  VIS_SLOW_PHASE as SLOW_PHASE,
  VIS_SLOW_STEP as SLOW_STEP,
} from "./constants";

/** Peak-meter ballistics: fast attack, slow release. A length mismatch re-syncs to the target. */
export function smoothed(previous: number[], target: number[], attack: number, release: number): number[] {
  if (previous.length !== target.length) return target;
  const a = Math.min(1, Math.max(0, attack));
  const r = Math.min(1, Math.max(0, release));
  return previous.map((prev, i) => {
    const tgt = target[i] ?? 0;
    return prev + (tgt - prev) * (tgt > prev ? a : r);
  });
}

/** Raw target heights `0...1` for one frame; all zeros when not playing. */
export function barTargets(barCount: number, phase: number, playing: boolean): number[] {
  if (!(barCount > 0)) return [];
  if (!playing || !Number.isFinite(phase)) return Array.from({ length: barCount }, () => 0);
  return Array.from({ length: barCount }, (_, index) => {
    const fast = Math.abs(Math.sin(phase * (FAST_BASE + FAST_STEP * index) + index * PHASE_STEP));
    const slow = SLOW_MEAN + SLOW_DEPTH * Math.sin(phase * (SLOW_BASE + SLOW_STEP * index) + index * SLOW_PHASE);
    return Math.min(1, Math.max(0, FLOOR + RANGE * fast * slow));
  });
}

/** The next frame, eased from `previous`. */
export function stepBars(previous: number[], barCount: number, phase: number, playing: boolean): number[] {
  return smoothed(previous, barTargets(barCount, phase, playing), BAR_ATTACK, BAR_RELEASE);
}

export const barsSettled = (bars: number[]): boolean => bars.every((bar) => bar < BAR_SETTLED);
