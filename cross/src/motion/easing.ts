// SwiftUI's .easeOut is the unit curve with control points (0, 0) and (0.58, 1). Reduce Motion
// uses it, with the duration from tokens. These are curve-shape constants, not durations.
const CONTROL_X = 0.58;
const CONTROL_Y = 1;

const bezier = (u: number, control: number): number => {
  const inverse = 1 - u;
  return 3 * inverse * u * u * control + u * u * u;
};

/** Eased progress for linear progress `x` in 0...1. */
export function easeOut(x: number): number {
  if (x <= 0) return 0;
  if (x >= 1) return 1;
  let low = 0;
  let high = 1;
  let u = x;
  // Bisection: x(u) is monotonic for these control points.
  for (let pass = 0; pass < 40; pass += 1) {
    u = (low + high) / 2;
    if (bezier(u, CONTROL_X) < x) low = u;
    else high = u;
  }
  return bezier(u, CONTROL_Y);
}
