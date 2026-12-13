// Width of one line of text in a type role, for the peek that hugs its row. No canvas (tests,
// server rendering) answers 0, which the layout treats as "no text yet".
import { fontStack, typeScale, type TypeRoleName } from "./spacing.provisional";

let context: CanvasRenderingContext2D | null | undefined;

export function textWidth(text: string, role: TypeRoleName): number {
  if (text === "") return 0;
  if (context === undefined) {
    context = typeof document === "undefined" ? null : document.createElement("canvas").getContext("2d");
  }
  if (!context) return 0;
  const r = typeScale[role];
  context.font = `${r.weight} ${r.size}px ${fontStack}`;
  return context.measureText(text).width;
}
