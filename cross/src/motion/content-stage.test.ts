import { describe, expect, it } from "vitest";
import { motion } from "../tokens";
import { ContentStageMotion, hiddenStage, shownStage, stageStyle } from "./content-stage";
import { ManualLoop } from "./fake-clock";

const FRAME = 1 / 120;

describe("content stage", () => {
  it("hidden and shown come from tokens", () => {
    expect(hiddenStage).toEqual({
      opacity: 0,
      blur: motion.tuning.contentBlur,
      scaleX: motion.tuning.contentScaleX,
    });
    expect(shownStage).toEqual({ opacity: 1, blur: 0, scaleX: 1 });
  });

  it("show waits the content delay, then opacity, blur and scaleX move together", () => {
    const loop = new ManualLoop();
    const stage = new ContentStageMotion(hiddenStage, { clock: loop, scheduler: loop });
    stage.show();
    loop.advance(motion.tuning.contentInDelay / 2);
    expect(stage.stage).toEqual(hiddenStage);
    loop.advance(motion.tuning.contentInDelay / 2 + FRAME * 6);
    const mid = stage.stage;
    expect(mid.opacity).toBeGreaterThan(0);
    expect(mid.blur).toBeLessThan(hiddenStage.blur);
    expect(mid.scaleX).toBeGreaterThan(hiddenStage.scaleX);
    for (let index = 0; index < 240; index += 1) loop.advance(FRAME);
    expect(stage.stage).toEqual(shownStage);
  });

  it("hide leaves at once, with no delay", () => {
    const loop = new ManualLoop();
    const stage = new ContentStageMotion(shownStage, { clock: loop, scheduler: loop });
    stage.hide();
    loop.advance(FRAME * 2);
    expect(stage.stage.opacity).toBeLessThan(1);
  });

  it("Reduce Motion fades only: no blur, no scale, no delay", () => {
    const loop = new ManualLoop();
    const stage = new ContentStageMotion(
      { opacity: 0, blur: 0, scaleX: 1 },
      { clock: loop, scheduler: loop, reduceMotion: () => true },
    );
    stage.show();
    loop.advance(FRAME);
    expect(stage.stage.opacity).toBeGreaterThan(0);
    expect(stage.stage.blur).toBe(0);
    expect(stage.stage.scaleX).toBe(1);
  });

  it("stageStyle clamps what an overshooting spring can push out of range", () => {
    const style = stageStyle({ opacity: 1.04, blur: -0.2, scaleX: 1.03 });
    expect(style.opacity).toBe("1");
    expect(style.filter).toBe("blur(0px)");
    expect(style.transform).toBe("scaleX(1.03)");
    expect(style.transformOrigin).toBe("50% 0");
  });
});
