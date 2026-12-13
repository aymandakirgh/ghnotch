import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

// Sizes and durations come from tokens.json. A numeric literal in the state or layout code is a
// size or duration that tokens do not know about, so the scan fails on any number other than 0, 1, 2.
// constants.ts is the one allow-listed file: it holds the three values with no token yet.
const dirs = [import.meta.dirname, join(import.meta.dirname, "..", "layout")];
const allowed = new Set(["0", "1", "2"]);
const exempt = new Set(["constants.ts"]);

/** Numeric literals in `source`, ignoring comments and string contents. */
export function numericLiterals(source: string): string[] {
  const stripped = source
    .replace(/\/\*[\s\S]*?\*\//g, " ")
    .replace(/\/\/[^\n]*/g, " ")
    .replace(/`(?:\\.|[^`\\])*`|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'/g, '""');
  return [...stripped.matchAll(/(?<![\w.$])\d[\d_]*(?:\.\d+)?(?:e[+-]?\d+)?/gi)]
    .map((m) => m[0])
    .filter((n) => !allowed.has(n));
}

describe("no literal sizes or durations outside tokens", () => {
  it("the scanner flags a size and a duration", () => {
    expect(numericLiterals("const w = 380; const t = 0.15; const ok = x * 2 + 1;")).toEqual(["380", "0.15"]);
    expect(numericLiterals('// 380 px\nconst s = "380px"; /* 20 */ const n = 1_000;')).toEqual(["1_000"]);
  });

  it("src/state and src/layout hold none", () => {
    const offenders: string[] = [];
    let scanned = 0;
    for (const dir of dirs) {
      for (const file of readdirSync(dir)) {
        if (!file.endsWith(".ts") || file.endsWith(".test.ts") || exempt.has(file)) continue;
        scanned += 1;
        for (const literal of numericLiterals(readFileSync(join(dir, file), "utf8"))) {
          offenders.push(`${file}: ${literal}`);
        }
      }
    }
    expect(scanned).toBeGreaterThan(10);
    expect(offenders).toEqual([]);
  });
});
