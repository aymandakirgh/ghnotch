// Fails on a padding, size or duration literal in src/ui (and the battery and clock components).
// Every number comes from spacing.provisional.ts or tokens.json; only 0 and 1 are structural.
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

const SRC = join(import.meta.dirname, "..");
// Explicit list: other slices own the rest of src/ui and add their own checks.
const FILES = [
  join("ui", "Island.tsx"),
  join("ui", "Collapsed.tsx"),
  join("ui", "Expanded.tsx"),
  join("ui", "AIAnswer.tsx"),
  join("ui", "AiIsland.tsx"),
  join("ui", "AiOrb.tsx"),
  join("ui", "CommandBar.tsx"),
  join("ui", "icons.tsx"),
  join("ui", "useCommandBar.ts"),
  join("battery", "BatteryIndicator.tsx"),
  join("settings", "SettingsApp.tsx"),
];

const strip = (source: string): string => source.replace(/\/\*[\s\S]*?\*\//g, "").replace(/\/\/.*$/gm, "");
const ALLOWED = new Set(["0", "1"]);

export function findLiterals(file: string, source: string): string[] {
  const hits: string[] = [];
  for (const [index, line] of strip(source).split("\n").entries()) {
    const where = `${file}:${index + 1}: ${line.trim()}`;
    // Unit literals inside strings: "12px", "0.15s", `${x}ms`, "50%".
    if (/\d(?:px|ms|s|em|rem|%)(?![\w])/.test(line.replace(/\$\{[^}]*\}/g, ""))) hits.push(`unit literal ${where}`);
    const bare = line.replace(/"[^"]*"|'[^']*'|`[^`]*`/g, "");
    for (const match of bare.matchAll(/(?<![\w.#])(\d+(?:\.\d+)?)(?![\w.])/g)) {
      if (!ALLOWED.has(match[1] ?? "")) hits.push(`number ${match[1]} ${where}`);
    }
  }
  return hits;
}

describe("no padding, size or duration literals in src/ui", () => {
  it("scans the components", () => {
    expect(FILES).toEqual(expect.arrayContaining([join("ui", "Island.tsx"), join("ui", "Collapsed.tsx"), join("ui", "Expanded.tsx")]));
  });
  it("finds none", () => {
    const hits = FILES.flatMap((file) => findLiterals(file, readFileSync(join(SRC, file), "utf8")));
    expect(hits).toEqual([]);
  });
  it("negative control: planted padding, font size and duration are flagged", () => {
    expect(findLiterals("x.tsx", "const a = { padding: 12 };").length).toBe(1);
    expect(findLiterals("x.tsx", 'const a = { fontSize: "13px" };').length).toBe(1);
    expect(findLiterals("x.tsx", "const a = { transition: `opacity 0.15s` };").length).toBe(1);
    expect(findLiterals("x.tsx", "const a = { padding: spacing.m, opacity: 0 };")).toEqual([]);
  });
});
