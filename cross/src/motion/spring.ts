// Closed-form solution of the mass-1 spring SwiftUI's spring(response:dampingFraction:) models.
// Stiffness and damping come from tokens.json (generated from MotionTuning.swift); nothing here
// holds a spring number. Position is analytic in t, so 60, 120 and 144 Hz frames sample one curve.
import { motion, type MotionRoleName } from "../tokens";

export interface SpringSpec {
  stiffness: number;
  damping: number;
}

/** Offset from the target and its rate of change, both at one instant. */
export interface SpringSample {
  offset: number;
  velocity: number;
}

// dampingFraction 1 reaches the critical branch through floating point, so it needs a tolerance.
const CRITICAL_TOLERANCE = 1e-9;

export const springForRole = (role: MotionRoleName): SpringSpec => {
  const { stiffness, damping } = motion.roles[role];
  return { stiffness, damping };
};

/**
 * State `t` seconds after the spring is released with `offset0` from its target and `velocity0`.
 * Solves x'' = -k x - c x' exactly for the under-, critically and over-damped cases.
 */
export function sampleSpring(
  spec: SpringSpec,
  offset0: number,
  velocity0: number,
  t: number,
): SpringSample {
  if (t <= 0) return { offset: offset0, velocity: velocity0 };
  const omega = Math.sqrt(spec.stiffness);
  const zeta = spec.damping / (2 * omega);

  if (Math.abs(zeta - 1) < CRITICAL_TOLERANCE) {
    const decay = Math.exp(-omega * t);
    const lead = velocity0 + omega * offset0;
    return {
      offset: (offset0 + lead * t) * decay,
      velocity: (lead - omega * (offset0 + lead * t)) * decay,
    };
  }

  if (zeta < 1) {
    const damped = omega * Math.sqrt(1 - zeta * zeta);
    const decay = Math.exp(-zeta * omega * t);
    const sin = Math.sin(damped * t);
    const cos = Math.cos(damped * t);
    const sinCoeff = (velocity0 + zeta * omega * offset0) / damped;
    return {
      offset: decay * (offset0 * cos + sinCoeff * sin),
      velocity:
        decay * ((sinCoeff * damped - zeta * omega * offset0) * cos -
          (offset0 * damped + zeta * omega * sinCoeff) * sin),
    };
  }

  const root = omega * Math.sqrt(zeta * zeta - 1);
  const slow = -zeta * omega + root;
  const fast = -zeta * omega - root;
  const fastWeight = (velocity0 - slow * offset0) / (fast - slow);
  const slowWeight = offset0 - fastWeight;
  const slowTerm = slowWeight * Math.exp(slow * t);
  const fastTerm = fastWeight * Math.exp(fast * t);
  return { offset: slowTerm + fastTerm, velocity: slow * slowTerm + fast * fastTerm };
}

export interface StepResponse {
  overshootPercent: number;
  settleSeconds: number;
}

/**
 * Unit-step response sampled every `step` seconds up to `horizon`, the same measurement as
 * SpringResponse.simulate: peak excursion past the target, and the last time outside `band`.
 */
export function stepResponse(
  spec: SpringSpec,
  band: number,
  step: number,
  horizon: number,
): StepResponse {
  let peak = 0;
  let lastOutside = 0;
  const count = Math.round(horizon / step);
  for (let index = 1; index <= count; index += 1) {
    const time = index * step;
    const position = 1 + sampleSpring(spec, -1, 0, time).offset;
    peak = Math.max(peak, position);
    if (Math.abs(position - 1) > band) lastOutside = time;
  }
  return { overshootPercent: Math.max(0, peak - 1) * 100, settleSeconds: lastOutside };
}
