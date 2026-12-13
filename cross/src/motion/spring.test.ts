import { describe, expect, it } from "vitest";
import fixture from "../../fixtures/motion.json";
import { motion, type MotionRoleName } from "../tokens";
import { MotionAnimator } from "./animator";
import { ManualLoop } from "./fake-clock";
import { sampleSpring, springForRole, stepResponse } from "./spring";

// The Swift oracle's own measurement grid (SpringResponse.simulate).
const GRID_STEP = 0.0002;
const GRID_HORIZON = 4;
const FRAME_60 = 1 / 60;
const FRAME_120 = 1 / 120;
const FRAME_144 = 1 / 144;

const roles = Object.keys(motion.roles) as MotionRoleName[];

describe("spring against the Swift oracle (fixtures/motion.json)", () => {
  it("covers every role in tokens", () => {
    expect(fixture.cases.map((entry) => entry.role).sort()).toEqual([...roles].sort());
  });

  for (const entry of fixture.cases) {
    const role = entry.role as MotionRoleName;
    it(`${role}: overshoot and settle within 1 % of the oracle`, () => {
      const result = stepResponse(springForRole(role), fixture.constants.band, GRID_STEP, GRID_HORIZON);
      const overshootTolerance = Math.max(entry.overshootPercent * 0.01, 0.001);
      expect(Math.abs(result.overshootPercent - entry.overshootPercent)).toBeLessThanOrEqual(overshootTolerance);
      expect(Math.abs(result.settleSeconds - entry.settleSeconds)).toBeLessThanOrEqual(entry.settleSeconds * 0.01);
    });

    it(`${role}: inside its MotionTargets bounds`, () => {
      const result = stepResponse(springForRole(role), fixture.constants.band, GRID_STEP, GRID_HORIZON);
      expect(result.overshootPercent).toBeGreaterThanOrEqual(entry.target.overshootMin);
      expect(result.overshootPercent).toBeLessThanOrEqual(entry.target.overshootMax);
      expect(result.settleSeconds).toBeLessThanOrEqual(entry.target.settleMax);
    });
  }

  it("open overshoots 4-8 % and settles by 420 ms, close stays under 2 %", () => {
    const open = stepResponse(springForRole("open"), motion.band, GRID_STEP, GRID_HORIZON);
    const close = stepResponse(springForRole("close"), motion.band, GRID_STEP, GRID_HORIZON);
    expect(open.overshootPercent).toBeGreaterThan(motion.targets.open.overshootMin);
    expect(open.overshootPercent).toBeLessThan(motion.targets.open.overshootMax);
    expect(open.settleSeconds).toBeLessThanOrEqual(motion.targets.open.settleMax);
    expect(close.overshootPercent).toBeLessThanOrEqual(motion.targets.close.overshootMax);
    expect(close.settleSeconds).toBeLessThan(open.settleSeconds);
  });

  it("negative control: a dampingFraction that is too high misses the open target", () => {
    const { response } = motion.roles.open;
    const stiff = (2 * Math.PI / response) ** 2;
    const damped = { stiffness: stiff, damping: (4 * Math.PI * (motion.roles.open.dampingFraction + 0.24)) / response };
    const result = stepResponse(damped, motion.band, GRID_STEP, GRID_HORIZON);
    expect(result.overshootPercent).toBeLessThan(motion.targets.open.overshootMin);
  });

  it("matches an RK4 integration of the same spring (all three damping regimes)", () => {
    const regimes = [
      springForRole("open"),
      springForRole("contentIn"),
      { stiffness: springForRole("open").stiffness, damping: springForRole("open").damping * 3 },
    ];
    for (const spec of regimes) {
      let offset = -1;
      let velocity = 3;
      const sample = (position: number, speed: number): number =>
        -spec.stiffness * position - spec.damping * speed;
      for (let index = 0; index < 1500; index += 1) {
        const dt = GRID_STEP;
        const k1p = velocity;
        const k1v = sample(offset, velocity);
        const k2p = velocity + 0.5 * dt * k1v;
        const k2v = sample(offset + 0.5 * dt * k1p, velocity + 0.5 * dt * k1v);
        const k3p = velocity + 0.5 * dt * k2v;
        const k3v = sample(offset + 0.5 * dt * k2p, velocity + 0.5 * dt * k2v);
        const k4p = velocity + dt * k3v;
        const k4v = sample(offset + dt * k3p, velocity + dt * k3v);
        offset += (dt / 6) * (k1p + 2 * k2p + 2 * k3p + k4p);
        velocity += (dt / 6) * (k1v + 2 * k2v + 2 * k3v + k4v);
      }
      const exact = sampleSpring(spec, -1, 3, 1500 * GRID_STEP);
      expect(exact.offset).toBeCloseTo(offset, 6);
      expect(exact.velocity).toBeCloseTo(velocity, 4);
    }
  });
});

describe("animator", () => {
  const run = (frame: number, seconds: number, role: MotionRoleName): number[] => {
    const loop = new ManualLoop();
    const animator = new MotionAnimator([0], { clock: loop, scheduler: loop });
    animator.animateTo([100], role);
    const values: number[] = [];
    for (let elapsed = 0; elapsed < seconds; elapsed += frame) {
      loop.advance(frame);
      values.push(animator.value[0] ?? 0);
    }
    return values;
  };

  it("60, 120 and 144 Hz frames sample the same curve", () => {
    const sixty = run(FRAME_60, 0.5, "open");
    const oneTwenty = run(FRAME_120, 0.5, "open");
    const oneFortyFour = run(FRAME_144, 0.5, "open");
    // t = 0.1 s is frame 6, 12 and 14.4 -> compare at a shared instant via the closed form.
    const exact = 100 + sampleSpring(springForRole("open"), -100, 0, FRAME_60 * 6).offset;
    expect(sixty[5]).toBeCloseTo(exact, 6);
    expect(oneTwenty[11]).toBeCloseTo(exact, 6);
    const hz144 = 100 + sampleSpring(springForRole("open"), -100, 0, FRAME_144 * 10).offset;
    expect(oneFortyFour[9]).toBeCloseTo(hz144, 6);
  });

  it("open overshoots 4-8 % when sampled at 120 Hz and ends exactly on target", () => {
    const values = run(FRAME_120, 1.5, "open");
    const peak = Math.max(...values);
    expect(peak).toBeGreaterThan(104);
    expect(peak).toBeLessThan(108);
    expect(values.at(-1)).toBe(100);
  });

  it("an interruption mid-flight keeps position and velocity", () => {
    const loop = new ManualLoop();
    const animator = new MotionAnimator([0], { clock: loop, scheduler: loop });
    animator.animateTo([100], "open");
    loop.advance(0.1);
    const position = animator.value[0] ?? 0;
    const velocity = animator.velocity[0] ?? 0;
    expect(velocity).toBeGreaterThan(0);

    animator.animateTo([0], "close");
    expect(animator.value[0]).toBeCloseTo(position, 9);
    expect(animator.velocity[0]).toBeCloseTo(velocity, 6);

    // One millisecond later the new spring has moved by about velocity * dt: no jump, no restart.
    const probe = 0.001;
    loop.advance(probe);
    expect((animator.value[0] ?? 0) - position).toBeCloseTo(velocity * probe, 1);
  });

  it("retargeting to the same value in flight does not reset to rest", () => {
    const loop = new ManualLoop();
    const animator = new MotionAnimator([0], { clock: loop, scheduler: loop });
    animator.animateTo([100], "open");
    loop.advance(0.05);
    const before = animator.velocity[0] ?? 0;
    animator.animateTo([100], "open");
    expect(animator.velocity[0]).toBeCloseTo(before, 6);
  });

  it("the frame loop stops once the spring is at rest", () => {
    const loop = new ManualLoop();
    const animator = new MotionAnimator([0], { clock: loop, scheduler: loop });
    animator.animateTo([100], "close");
    for (let frame = 0; frame < 600; frame += 1) loop.advance(FRAME_60);
    expect(animator.isMoving).toBe(false);
    expect(loop.queued).toBe(0);
  });

  it("holds position during a delay, then springs", () => {
    const loop = new ManualLoop();
    const animator = new MotionAnimator([0], { clock: loop, scheduler: loop });
    animator.animateTo([100], "contentIn", { delay: motion.tuning.contentInDelay });
    loop.advance(motion.tuning.contentInDelay / 2);
    expect(animator.value[0]).toBe(0);
    loop.advance(motion.tuning.contentInDelay / 2 + FRAME_60);
    expect(animator.value[0]).toBeGreaterThan(0);
  });

  it("Reduce Motion has zero overshoot for every role and lasts reduceMotionDuration", () => {
    for (const role of roles) {
      const loop = new ManualLoop();
      const animator = new MotionAnimator([0], { clock: loop, scheduler: loop, reduceMotion: () => true });
      animator.animateTo([100], role);
      let previous = 0;
      let elapsed = 0;
      while (animator.isMoving && elapsed < GRID_HORIZON) {
        loop.advance(FRAME_120);
        elapsed += FRAME_120;
        const value = animator.value[0] ?? 0;
        expect(value).toBeLessThanOrEqual(100);
        expect(value).toBeGreaterThanOrEqual(previous);
        previous = value;
      }
      expect(previous).toBe(100);
      expect(elapsed).toBeLessThanOrEqual(motion.tuning.reduceMotionDuration + FRAME_120 * 2);
    }
  });
});
