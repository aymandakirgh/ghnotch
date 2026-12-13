// Fails when a duration or spring number is written into src/motion. Everything comes from
// tokens.json; the only numbers allowed are structural ones listed below.
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

const DIR = import.meta.dirname;
const SKIP = /(\.test\.ts|fake-clock\.ts)$/;

// The easeOut curve shape lives in one file; island-path keeps the Swift 0.01 threshold.
const ALLOWED_DECIMALS: Record<string, string[]> = {
  "easing.ts": ["0.58"],
  "island-path.ts": ["0.01"],
  "animator.ts": [],
};
const ALLOWED_INTEGERS = new Set(["0", "1", "2", "3", "4", "5", "6", "10", "40", "100", "1000"]);

const strip = (source: string): string =>
  source.replace(/\/\*[\s\S]*?\*\//g, "").replace(/\/\/.*$/gm, "");

const NAMED = /\b(?:duration|delay|response|dampingFraction|damping|stiffness|mass|timeout|interval|period)\b\s*[:=(,]\s*-?\d/i;
const UNITS = /\b\d+(?:\.\d+)?\s*(?:ms|s)\b/;

export function findLiterals(file: string, source: string): string[] {
  const code = strip(source);
  const found: string[] = [];
  for (const [index, line] of code.split("\n").entries()) {
    if (NAMED.test(line)) found.push(`${file}:${index + 1} named duration or spring number: ${line.trim()}`);
    if (UNITS.test(line.replace(/\$\{[^}]*\}/g, ""))) found.push(`${file}:${index + 1} number with a time unit: ${line.trim()}`);
    const bare = line.replace(/"[^"]*"|'[^']*'|`[^`]*`/g, "");
    for (const match of bare.matchAll(/(?<![\w.])(\d+(?:\.\d+)?(?:e-?\d+)?)(?![\w.])/g)) {
      const value = match[1] ?? "";
      const allowed = value.includes("e")
        ? value === "1e-9"
        : value.includes(".")
        ? (ALLOWED_DECIMALS[file] ?? []).includes(value)
        : ALLOWED_INTEGERS.has(value);
      if (!allowed) found.push(`${file}:${index + 1} literal ${value}: ${line.trim()}`);
    }
  }
  return found;
}

describe("no duration or spring literals in src/motion", () => {
  const files = readdirSync(DIR).filter((name) => name.endsWith(".ts") && !SKIP.test(name));

  it("scans the source files", () => {
    expect(files).toEqual(expect.arrayContaining(["spring.ts", "animator.ts", "island-path.ts"]));
  });

  it("finds none", () => {
    const hits = files.flatMap((name) => findLiterals(name, readFileSync(join(DIR, name), "utf8")));
    expect(hits).toEqual([]);
  });

  it("negative control: the scanner flags a planted spring and a planted duration", () => {
    expect(findLiterals("x.ts", "const a = spring({ response: 0.38, dampingFraction: 0.66 });").length).toBeGreaterThan(0);
    expect(findLiterals("x.ts", "setTimeout(done, 150);").length).toBeGreaterThan(0);
    expect(findLiterals("x.ts", 'const d = "0.15s";').length).toBeGreaterThan(0);
    expect(findLiterals("x.ts", "const duration = 150;").length).toBeGreaterThan(0);
  });
});
