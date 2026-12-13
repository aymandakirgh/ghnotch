import { describe, expect, it } from "vitest";
import { renderInline } from "../ai/answer-text";
import { BOLD, CODE, ITALIC, LINK, paragraphRanges, styledChars } from "./answer-markup";

const text = (md: string): string => styledChars(md).map((c) => c.ch).join("");
const flagsAt = (md: string, index: number): number => styledChars(md)[index]?.flags ?? -1;

describe("styledChars", () => {
  it("has the same text as renderInline, so chunk offsets still line up", () => {
    for (const md of ["**bold** and *it* and `code` and [a link](https://x.y)", "a **bol", "plain", "`a`*b*", "snake_case_name and _it_", "🇮🇹 **é**"]) {
      expect(text(md)).toBe(renderInline(md));
    }
  });
  it("styles each kind", () => {
    expect(flagsAt("**b** i", 0)).toBe(BOLD);
    expect(flagsAt("*i*", 0)).toBe(ITALIC);
    expect(flagsAt("`c`", 0)).toBe(CODE);
    expect(flagsAt("[l](u)", 0)).toBe(LINK);
    expect(flagsAt("**b** i", 2)).toBe(0);
  });
  it("leaves a half-streamed marker plain", () => {
    expect(styledChars("a **bol").every((c) => c.flags === 0)).toBe(true);
  });
});

describe("paragraphRanges", () => {
  const ranges = (text: string) => paragraphRanges(text.split("").map((ch) => ({ ch, flags: 0 })));
  it("splits on a blank line and keeps single newlines inside a paragraph", () => {
    expect(ranges("ab\n\ncd\nef")).toEqual([[0, 2], [4, 9]]);
  });
  it("treats longer runs of newlines as one gap and ignores them at the ends", () => {
    expect(ranges("\n\nab\n\n\n\ncd\n\n")).toEqual([[2, 4], [8, 10]]);
  });
  it("one paragraph and empty text", () => {
    expect(ranges("hello")).toEqual([[0, 5]]);
    expect(ranges("")).toEqual([]);
  });
});
