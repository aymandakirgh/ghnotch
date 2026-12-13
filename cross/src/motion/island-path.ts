// Port of IslandShape.path: top-anchored, horizontally centred outline with continuous
// (squircle) corners, each three cubic Béziers, and the concave shoulder flaring outward at
// the top. Rendered as an SVG path string for clip-path or a <path>.
import { normalizeGeometry, SMOOTHING, type IslandGeometry } from "./island-geometry";

export interface Rect {
  width: number;
  height: number;
}

export type PathSegment =
  | { op: "M" | "L"; x: number; y: number }
  | { op: "C"; x1: number; y1: number; x2: number; y2: number; x: number; y: number }
  | { op: "Z" };

interface Point {
  x: number;
  y: number;
}

interface Vector {
  dx: number;
  dy: number;
}

// Below this a corner or flare is treated as absent, as in the Swift source.
const NEGLIGIBLE = 0.01;
const PRECISION = 3;

/** The geometry as drawn: sanitised, radii clamped, body and flare forced inside `bounds`. */
export function drawnGeometry(geometry: IslandGeometry, bounds: Rect): IslandGeometry {
  const fitted = normalizeGeometry(geometry);
  const boundsWidth = Number.isFinite(bounds.width) ? Math.max(0, bounds.width) : 0;
  const boundsHeight = Number.isFinite(bounds.height) ? Math.max(0, bounds.height) : 0;
  fitted.width = Math.min(fitted.width, boundsWidth);
  fitted.height = Math.min(fitted.height, boundsHeight);
  // The flare sits outside the body on both sides, so it must fit in the leftover width.
  fitted.shoulder = Math.min(fitted.shoulder, Math.max(0, (boundsWidth - fitted.width) / 2));
  return normalizeGeometry(fitted);
}

export function islandSegments(geometry: IslandGeometry, bounds: Rect): PathSegment[] {
  const geo = drawnGeometry(geometry, bounds);
  if (
    !Number.isFinite(bounds.width) || !Number.isFinite(bounds.height) ||
    bounds.width <= 0 || bounds.height <= 0 || geo.width <= 0 || geo.height <= 0
  ) {
    return [];
  }

  const left = bounds.width / 2 - geo.width / 2;
  const right = left + geo.width;
  const top = 0;
  const bottom = top + geo.height;
  const flare = geo.shoulder > NEGLIGIBLE ? geo.shoulder : 0;

  const reach = Math.min(geo.width, geo.height) / 2;
  const extent = (radius: number): number => Math.min((1 + SMOOTHING) * radius, reach);
  const topLeftExtent = flare > 0 ? flare : extent(geo.topLeft);
  const topRightExtent = flare > 0 ? flare : extent(geo.topRight);
  const bottomLeftExtent = extent(geo.bottomLeft);
  const bottomRightExtent = extent(geo.bottomRight);

  const out: PathSegment[] = [];
  const line = (x: number, y: number): void => void out.push({ op: "L", x, y });

  if (flare > 0) {
    out.push({ op: "M", x: left - flare, y: top });
    line(right + flare, top);
  } else {
    out.push({ op: "M", x: left + topLeftExtent, y: top });
    line(right - topRightExtent, top);
  }
  // With a shoulder the top corner is the concave flare: the incoming edge runs the other way
  // and the corner point sits on the body edge.
  const topIncoming: Vector = flare > 0 ? { dx: -1, dy: 0 } : { dx: 1, dy: 0 };
  const topOutgoing: Vector = flare > 0 ? { dx: -1, dy: 0 } : { dx: 1, dy: 0 };
  addCorner(out, { x: right, y: top }, topIncoming, { dx: 0, dy: 1 }, topRightExtent);
  line(right, bottom - bottomRightExtent);
  addCorner(out, { x: right, y: bottom }, { dx: 0, dy: 1 }, { dx: -1, dy: 0 }, bottomRightExtent);
  line(left + bottomLeftExtent, bottom);
  addCorner(out, { x: left, y: bottom }, { dx: -1, dy: 0 }, { dx: 0, dy: -1 }, bottomLeftExtent);
  line(left, top + topLeftExtent);
  addCorner(out, { x: left, y: top }, { dx: 0, dy: -1 }, topOutgoing, topLeftExtent);
  out.push({ op: "Z" });
  return out;
}

/**
 * One continuous corner. `corner` is where the two straight edges would meet, `along` the unit
 * direction of travel into it, `across` the unit direction out of it. The curve starts `extent`
 * before the corner and ends `extent` after it: a lead-in cubic whose handle grows from zero
 * curvature, a short circular section, and the mirror lead-out.
 */
function addCorner(
  out: PathSegment[],
  corner: Point,
  along: Vector,
  across: Vector,
  extent: number,
): void {
  if (extent <= NEGLIGIBLE) {
    out.push({ op: "L", x: corner.x, y: corner.y });
    return;
  }
  const xi = SMOOTHING;
  const radius = extent / (1 + xi);
  const arcMeasure = (Math.PI / 2) * (1 - xi);
  const chord = Math.sin(arcMeasure / 2) * radius * Math.SQRT2;
  const alpha = (Math.PI / 2 - arcMeasure) / 2;
  const beta = (Math.PI / 4) * xi;
  const lead = radius * Math.tan(alpha / 2);
  const tail = lead * Math.cos(beta);
  const rise = tail * Math.tan(beta);
  const blend = (extent - chord - tail - rise) / 3;
  const ramp = 2 * blend;

  const start: Point = { x: corner.x - along.dx * extent, y: corner.y - along.dy * extent };
  const point = (origin: Point, forward: number, sideways: number): Point => ({
    x: origin.x + along.dx * forward + across.dx * sideways,
    y: origin.y + along.dy * forward + across.dy * sideways,
  });
  const curve = (c1: Point, c2: Point, to: Point): void =>
    void out.push({ op: "C", x1: c1.x, y1: c1.y, x2: c2.x, y2: c2.y, x: to.x, y: to.y });

  out.push({ op: "L", x: start.x, y: start.y });
  const p3 = point(start, ramp + blend + tail, rise);
  curve(point(start, ramp, 0), point(start, ramp + blend, 0), p3);

  const handle = (4 / 3) * Math.tan(arcMeasure / 4) * radius;
  const p4 = point(p3, chord, chord);
  const sinB = Math.sin(beta);
  const cosB = Math.cos(beta);
  curve(point(p3, handle * cosB, handle * sinB), point(p4, -handle * sinB, -handle * cosB), p4);

  curve(
    point(p4, rise, tail),
    point(p4, rise, blend + tail),
    point(p4, rise, ramp + blend + tail),
  );
}

const fmt = (value: number): string => String(Number(value.toFixed(PRECISION)));

export function segmentsToPath(segments: readonly PathSegment[]): string {
  return segments
    .map((segment) => {
      if (segment.op === "Z") return "Z";
      if (segment.op === "C") {
        return `C${fmt(segment.x1)} ${fmt(segment.y1)} ${fmt(segment.x2)} ${fmt(segment.y2)} ${fmt(segment.x)} ${fmt(segment.y)}`;
      }
      return `${segment.op}${fmt(segment.x)} ${fmt(segment.y)}`;
    })
    .join("");
}

/** SVG path data for the island inside `bounds` (empty when nothing is drawable). */
export const islandPath = (geometry: IslandGeometry, bounds: Rect): string =>
  segmentsToPath(islandSegments(geometry, bounds));

/** The same outline as a CSS clip-path value. */
export const islandClipPath = (geometry: IslandGeometry, bounds: Rect): string => {
  const data = islandPath(geometry, bounds);
  return data === "" ? "none" : `path("${data}")`;
};
