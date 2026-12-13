// The island spring: one MotionAnimator over the 7-vector (width, height, four radii, shoulder).
import { MotionAnimator, type AnimateOptions, type AnimatorOptions } from "./animator";
import {
  geometryToVector,
  vectorToGeometry,
  type IslandGeometry,
} from "./island-geometry";
import { islandPath, type Rect } from "./island-path";
import type { MotionRoleName } from "../tokens";

export interface IslandMotionOptions extends Omit<AnimatorOptions, "onFrame" | "onSettle"> {
  bounds: () => Rect;
  /** Receives the drawn path on every frame. */
  onPath?: (path: string, geometry: IslandGeometry) => void;
}

export class IslandMotion {
  private readonly animator: MotionAnimator;
  private readonly bounds: () => Rect;

  constructor(initial: IslandGeometry, options: IslandMotionOptions) {
    this.bounds = options.bounds;
    const emit = (vector: readonly number[]): void => {
      const geometry = vectorToGeometry(vector);
      options.onPath?.(islandPath(geometry, this.bounds()), geometry);
    };
    this.animator = new MotionAnimator(geometryToVector(initial), {
      ...options,
      onFrame: emit,
      onSettle: emit,
    });
  }

  get geometry(): IslandGeometry {
    return vectorToGeometry(this.animator.value);
  }

  get path(): string {
    return islandPath(this.geometry, this.bounds());
  }

  get isMoving(): boolean {
    return this.animator.isMoving;
  }

  moveTo(target: IslandGeometry, role: MotionRoleName, options?: AnimateOptions): void {
    this.animator.animateTo(geometryToVector(target), role, options);
  }

  set(target: IslandGeometry): void {
    this.animator.set(geometryToVector(target));
  }
}
