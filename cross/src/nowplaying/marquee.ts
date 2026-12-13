// Port of MarqueeLogic.swift: hold at the start, scroll left through the text plus a gap, wrap,
// hold again. Nothing scrolls when the text fits. Time is an input, so every frame is a function.
import {
  MARQUEE_FADE,
  MARQUEE_GAP,
  MARQUEE_HOLD,
  MARQUEE_LEADING_FADE_AFTER,
  MARQUEE_SLACK,
  MARQUEE_SPEED,
} from "./constants";

export const marqueeSpeed = MARQUEE_SPEED;
export const marqueeHold = MARQUEE_HOLD;
export const marqueeGap = MARQUEE_GAP;
export const marqueeFade = MARQUEE_FADE;

/** True only when the box has a width and the text is wider than it by more than the slack. */
export function overflows(textWidth: number, containerWidth: number): boolean {
  return containerWidth > 0 && textWidth > containerWidth + MARQUEE_SLACK;
}

const nonNegative = (value: number): number => (value > 0 ? value : 0);

/** Seconds from one start of a hold to the next; 0 when there is nothing to scroll. */
export function loopDuration(textWidth: number, speed = marqueeSpeed, hold = marqueeHold, gap = marqueeGap): number {
  if (!(speed > 0 && textWidth > 0)) return 0;
  return nonNegative(hold) + (textWidth + nonNegative(gap)) / speed;
}

/** Horizontal offset (<= 0) `elapsed` seconds after the loop began. */
export function scrollOffset(
  textWidth: number,
  containerWidth: number,
  elapsed: number,
  speed = marqueeSpeed,
  hold = marqueeHold,
  gap = marqueeGap,
): number {
  if (!(speed > 0) || !Number.isFinite(textWidth) || !Number.isFinite(containerWidth) || !Number.isFinite(elapsed)) {
    return 0;
  }
  if (!overflows(textWidth, containerWidth)) return 0;
  const loop = loopDuration(textWidth, speed, hold, gap);
  if (!(loop > 0)) return 0;
  const phase = nonNegative(elapsed) % loop;
  const held = nonNegative(hold);
  return phase > held ? -(phase - held) * speed : 0;
}

/** The leading edge fades only once the text has left the start. */
export const fadesLeadingEdge = (offset: number): boolean => offset < -MARQUEE_LEADING_FADE_AFTER;
