// Port of IslandGeometry.swift: body size, four corner radii and the concave shoulder as one
// 7-vector, so a single spring drives them on the same clock.
import { islandStyle, layout, type IslandStyleName } from "../tokens";

export interface IslandGeometry {
  width: number;
  height: number;
  topLeft: number;
  topRight: number;
  bottomLeft: number;
  bottomRight: number;
  shoulder: number;
}

export const GEOMETRY_KEYS = [
  "width",
  "height",
  "topLeft",
  "topRight",
  "bottomLeft",
  "bottomRight",
  "shoulder",
] as const satisfies readonly (keyof IslandGeometry)[];

const sanitize = (value: number): number => (Number.isFinite(value) ? Math.max(0, value) : 0);

/** Non-finite and negative become 0, each radius clamps to min(width, height) / 2. */
export function normalizeGeometry(geometry: IslandGeometry): IslandGeometry {
  const width = sanitize(geometry.width);
  const height = sanitize(geometry.height);
  const limit = Math.min(width, height) / 2;
  const radius = (value: number): number => Math.min(sanitize(value), limit);
  return {
    width,
    height,
    topLeft: radius(geometry.topLeft),
    topRight: radius(geometry.topRight),
    bottomLeft: radius(geometry.bottomLeft),
    bottomRight: radius(geometry.bottomRight),
    shoulder: radius(geometry.shoulder),
  };
}

export const geometryToVector = (geometry: IslandGeometry): number[] =>
  GEOMETRY_KEYS.map((key) => geometry[key]);

/** Unclamped on purpose: a spring that overshoots may briefly make a radius negative. */
export function vectorToGeometry(vector: readonly number[]): IslandGeometry {
  const at = (index: number): number => vector[index] ?? 0;
  return {
    width: at(0),
    height: at(1),
    topLeft: at(2),
    topRight: at(3),
    bottomLeft: at(4),
    bottomRight: at(5),
    shoulder: at(6),
  };
}

/** Geometry for a state at a body size taken from the runtime layout, never a literal. */
export function geometryFor(
  style: IslandStyleName,
  size: { width: number; height: number },
): IslandGeometry {
  return normalizeGeometry({ width: size.width, height: size.height, ...islandStyle(style) });
}

/** Corner smoothing shared with IslandShape (0 is a circular arc). */
export const SMOOTHING: number = layout.smoothing;
