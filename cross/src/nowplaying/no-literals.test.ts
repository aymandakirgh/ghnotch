import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

// Sizes, durations and colours come from tokens.json, spacing.provisional.ts or constants.ts. The
// scan fails on a number other than 0, 1 or 2, on a colour literal, and on a px or time unit written
// into a string. constants.ts is the one allow-listed file; every value in it names its Swift source.
const UI_DIR = join(import.meta.dirname, "..", "ui");
const files = [
  ...readdirSync(import.meta.dirname)
    .filter((f) => /\.tsx?$/.test(f) && !f.endsWith(".test.ts") && f !== "constants.ts")
    .map((f) => join(import.meta.dirname, f)),
  ...readdirSync(UI_DIR)
    .filter((f) => /^NowPlaying.*\.tsx$/.test(f))
    .map((f) => join(UI_DIR, f)),
];
const allowed = new Set(["0", "1", "2"]);

const stripComments = (source: string): string => source.replace(/\/\*[\s\S]*?\*\//g, " ").replace(/\/\/[^\n]*/g, " ");

/** Numeric literals outside strings and comments. */
export function numericLiterals(source: string): string[] {
  const code = stripComments(source).replace(/`(?:\\.|[^`\\])*`|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'/g, '""');
  return [...code.matchAll(/(?<![\w.$])\d[\d_]*(?:\.\d+)?(?:e[+-]?\d+)?n?/gi)].map((m) => m[0]).filter((n) => !allowed.has(n));
}

/** Colours and units written inside strings or template text. */
export function stringLiterals(source: string): string[] {
  const code = stripComments(source);
  const found: string[] = [];
  for (const m of code.matchAll(/#[0-9a-f]{3,8}\b|\brgba?\(\s*\d|\bhsla?\(\s*\d|(?<![\w$])\d+(?:\.\d+)?(?:px|ms|s|rem|em)(?![\w])|(?<![\w$])(?!100%)\d+(?:\.\d+)?%/gi)) {
    found.push(m[0]);
  }
  return found;
}

describe("no literal sizes, durations or colours in the Now Playing code", () => {
  it("the scanner flags planted offenders and leaves allowed ones", () => {
    expect(numericLiterals("const w = 380; const t = 0.15; const ok = x * 2 + 1 + 0;")).toEqual(["380", "0.15"]);
    expect(numericLiterals('// 380 px\nconst s = "380"; /* 20 */')).toEqual([]);
    expect(stringLiterals('const c = "#73cdff"; const d = "12px"; const e = `${x}px`;')).toEqual(["#73cdff", "12px"]);
    expect(stringLiterals('style={{ color: "rgba(255, 255, 255, 0.5)", transition: "0.2s" }}')).toEqual(["rgba(2", "0.2s"]);
  });

  it("scans the module, the hook, the logic and every NowPlaying*.tsx", () => {
    const names = files.map((f) => f.slice(f.lastIndexOf("/") + 1));
    expect(names).toEqual(
      expect.arrayContaining(["logic.ts", "marquee.ts", "hooks.ts", "NowPlayingCard.tsx", "NowPlayingMarquee.tsx", "NowPlayingPeek.tsx", "NowPlayingActivity.tsx"]),
    );
    expect(files.length).toBeGreaterThanOrEqual(15);
  });

  it("finds no offender", () => {
    const offenders: string[] = [];
    for (const file of files) {
      const source = readFileSync(file, "utf8");
      const name = file.slice(file.lastIndexOf("/") + 1);
      for (const n of numericLiterals(source)) offenders.push(`${name}: number ${n}`);
      for (const s of stringLiterals(source)) offenders.push(`${name}: string literal ${s}`);
    }
    expect(offenders).toEqual([]);
  });
});
