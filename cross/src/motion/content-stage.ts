// Port of IslandContentStage: content fades in, sharpens out of a blur and widens from a narrowed
// horizontal scale on one spring, after a short delay so the shell leads. Reduce Motion drops the
// blur and the scale and only fades, on the eased fallback.
import { motion } from "../tokens";
import { MotionAnimator, type AnimatorOptions } from "./animator";

export interface ContentStage {
  opacity: number;
  blur: number;
  scaleX: number;
}

export const shownStage: ContentStage = { opacity: 1, blur: 0, scaleX: 1 };

/** Content that is not there yet (insertion start, removal end). */
export const hiddenStage: ContentStage = {
  opacity: 0,
  blur: motion.tuning.contentBlur,
  scaleX: motion.tuning.contentScaleX,
};

const toVector = (stage: ContentStage): number[] => [stage.opacity, stage.blur, stage.scaleX];

const toStage = (vector: readonly number[]): ContentStage => ({
  opacity: vector[0] ?? 0,
  blur: vector[1] ?? 0,
  scaleX: vector[2] ?? 1,
});

/** Inline style for a stage: scaled about the top centre, blur never negative, opacity clamped. */
export function stageStyle(stage: ContentStage): {
  opacity: string;
  filter: string;
  transform: string;
  transformOrigin: string;
} {
  const scale = Math.max(Number.EPSILON, stage.scaleX);
  return {
    opacity: String(Math.min(1, Math.max(0, stage.opacity))),
    filter: `blur(${Math.max(0, stage.blur)}px)`,
    transform: `scaleX(${scale})`,
    transformOrigin: "50% 0",
  };
}

export class ContentStageMotion {
  private readonly animator: MotionAnimator;
  private readonly options: AnimatorOptions;

  constructor(initial: ContentStage, options: Omit<AnimatorOptions, "onFrame" | "onSettle"> & {
    onStage?: (stage: ContentStage) => void;
  } = {}) {
    this.options = options;
    const emit = (vector: readonly number[]): void => options.onStage?.(toStage(vector));
    this.animator = new MotionAnimator(toVector(initial), {
      ...options,
      onFrame: emit,
      onSettle: emit,
    });
  }

  get stage(): ContentStage {
    return toStage(this.animator.value);
  }

  get isMoving(): boolean {
    return this.animator.isMoving;
  }

  /** Arrives on contentIn after the content delay (no delay under Reduce Motion). */
  show(reduceMotion = this.options.reduceMotion?.() ?? false): void {
    this.animator.animateTo(toVector(shownStage), "contentIn", {
      delay: reduceMotion ? 0 : motion.tuning.contentInDelay,
      reduceMotion,
    });
  }

  /** Leaves at once on contentOut. */
  hide(reduceMotion = this.options.reduceMotion?.() ?? false): void {
    const target = reduceMotion ? { ...hiddenStage, blur: 0, scaleX: 1 } : hiddenStage;
    this.animator.animateTo(toVector(target), "contentOut", { reduceMotion });
  }
}
