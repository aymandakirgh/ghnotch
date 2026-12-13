import { describe, expect, it } from "vitest";
import {
  fadesLeadingEdge,
  loopDuration,
  marqueeFade,
  marqueeGap,
  marqueeHold,
  marqueeSpeed,
  overflows,
  scrollOffset,
} from "./marquee";

// A column the width of the expanded card minus the art (a 380 wide island, 16 sides, 64 art, 12
// gap) and of the peek's text column. Widths come from a per-script advance model, so these tests
// check the overflow decision, not font metrics.
const CARD_COLUMN = 380 - 2 * 16 - 64 - 12;
const PEEK_COLUMN = 300 - 2 * 12 - 28 - 8;

const advance = (ch: string, size: number): number => {
  const code = ch.codePointAt(0) ?? 0;
  if (code >= 0x1100 && (code <= 0x11ff || (code >= 0x2e80 && code <= 0xffef))) return size; // CJK, kana, hangul, fullwidth
  if (code >= 0x1f000) return size * 1.2; // emoji
  if (code >= 0x0590 && code <= 0x06ff) return size * 0.55; // Hebrew, Arabic
  if (code >= 0x0e00 && code <= 0x0e7f) return size * 0.5; // Thai
  return size * 0.55; // Latin, Cyrillic, Greek on average
};
const width = (text: string, size: number): number => [...text].reduce((sum, ch) => sum + advance(ch, size), 0);

const TITLES: Record<string, string> = {
  latin: "The Long Way Back to the Harbour Lights (Extended Anniversary Mix)",
  german: "Donaudampfschifffahrtsgesellschaftskapitänsmütze und andere Geschichten",
  cyrillic: "Долгая дорога обратно к огням гавани и другие истории",
  japanese: "夜明けのハーバーライトへの長い道、そして遠い海の向こうへ",
  korean: "항구의 불빛으로 돌아가는 아주 긴 길과 먼 바다 너머의 이야기",
  arabic: "الطريق الطويل للعودة إلى أضواء الميناء وقصص أخرى كثيرة جدا",
  thai: "เส้นทางอันยาวไกลกลับสู่แสงไฟแห่งท่าเรือและเรื่องราวอื่นๆ อีกมากมาย",
  emoji: "🎵🎶🎵🎶🎵🎶🎵🎶🎵🎶🎵🎶🎵🎶🎵🎶🎵🎶🎵🎶🎵🎶",
  unbroken: "A".repeat(120),
};
const SHORT: Record<string, string> = {
  latin: "Harbour",
  japanese: "夜明け",
  emoji: "🎵",
  empty: "",
};

describe("overflow decision", () => {
  it("long titles in every script overflow the card and the peek column", () => {
    for (const [script, title] of Object.entries(TITLES)) {
      expect(overflows(width(title, 14), CARD_COLUMN), `${script} card`).toBe(true);
      expect(overflows(width(title, 11), PEEK_COLUMN), `${script} peek`).toBe(true);
    }
  });

  it("short titles never scroll", () => {
    for (const [script, title] of Object.entries(SHORT)) {
      expect(overflows(width(title, 14), CARD_COLUMN), script).toBe(false);
      expect(scrollOffset(width(title, 14), CARD_COLUMN, 100), script).toBe(0);
    }
  });

  it("a line within half a point of the box fits; a hair more does not", () => {
    expect(overflows(100.5, 100)).toBe(false);
    expect(overflows(100.51, 100)).toBe(true);
    expect(overflows(100, 100)).toBe(false);
  });

  it("a zero, negative or NaN box never scrolls (the minWidth: 0 failure mode starts here)", () => {
    expect(overflows(500, 0)).toBe(false);
    expect(overflows(500, -1)).toBe(false);
    expect(overflows(500, NaN)).toBe(false);
    expect(overflows(NaN, 100)).toBe(false);
    expect(scrollOffset(500, 0, 3)).toBe(0);
  });
});

describe("scroll offset", () => {
  const text = width(TITLES.latin ?? "", 14);

  it("rests at the start for the hold, then ticks left at the speed", () => {
    expect(scrollOffset(text, CARD_COLUMN, 0)).toBe(0);
    expect(scrollOffset(text, CARD_COLUMN, marqueeHold)).toBe(0);
    expect(scrollOffset(text, CARD_COLUMN, marqueeHold + 1)).toBeCloseTo(-marqueeSpeed);
  });

  it("wraps seamlessly: at the end of the loop the copy sits where the original began", () => {
    const loop = loopDuration(text);
    expect(loop).toBeCloseTo(marqueeHold + (text + marqueeGap) / marqueeSpeed);
    expect(scrollOffset(text, CARD_COLUMN, loop - 1e-6)).toBeCloseTo(-(text + marqueeGap), 3);
    expect(scrollOffset(text, CARD_COLUMN, loop + 0.5)).toBe(0);
    expect(scrollOffset(text, CARD_COLUMN, 5 * loop + marqueeHold + 2)).toBeCloseTo(-2 * marqueeSpeed, 3);
  });

  it("is never positive and never moves for bad input", () => {
    for (let t = 0; t < 200; t += 0.37) expect(scrollOffset(text, CARD_COLUMN, t)).toBeLessThanOrEqual(0);
    expect(scrollOffset(text, CARD_COLUMN, NaN)).toBe(0);
    expect(scrollOffset(text, CARD_COLUMN, Infinity)).toBe(0);
    expect(scrollOffset(text, CARD_COLUMN, -4)).toBe(0);
    expect(scrollOffset(text, CARD_COLUMN, 3, 0)).toBe(0);
    expect(loopDuration(0)).toBe(0);
  });

  it("fades the leading edge only after the text has left the start, with a 10 point soft edge", () => {
    expect(fadesLeadingEdge(0)).toBe(false);
    expect(fadesLeadingEdge(-0.4)).toBe(false);
    expect(fadesLeadingEdge(-0.6)).toBe(true);
    expect(marqueeFade).toBeGreaterThan(0);
  });
});
