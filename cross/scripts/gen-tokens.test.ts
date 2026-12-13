import { spawnSync } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { afterAll, describe, expect, it } from "vitest";
import { generate, parseOptionalEnum } from "./gen-tokens";

const HERE = dirname(fileURLToPath(import.meta.url));
const SCRIPT = join(HERE, "gen-tokens.ts");
const OUT = resolve(HERE, "../src/tokens.json");
const SWIFT = resolve(HERE, "../../gh-notch");
const SOURCES = [
  "Notch/MotionTuning.swift",
  "Notch/NotchPalette.swift",
  "Notch/IslandGeometry.swift",
  "Notch/IslandShape.swift",
  "Notch/NotchLayout.swift",
  "Notch/NotchGeometry.swift",
  "Notch/NotchStateMachine.swift",
  "Notch/NotchMotion.swift",
  "Features/NowPlaying/NowPlayingActivityLogic.swift",
];

const tmpDirs: string[] = [];
function copyOfSwift(): string {
  const root = mkdtempSync(join(tmpdir(), "ghn-tokens-"));
  tmpDirs.push(root);
  for (const rel of SOURCES) {
    mkdirSync(dirname(join(root, rel)), { recursive: true });
    cpSync(join(SWIFT, rel), join(root, rel));
  }
  return root;
}
function run(...args: string[]) {
  return spawnSync("node", [SCRIPT, ...args], { encoding: "utf8" });
}
afterAll(() => {
  for (const dir of tmpDirs) rmSync(dir, { recursive: true, force: true });
});

describe("gen-tokens", () => {
  it("--check passes on the committed tokens.json", () => {
    expect(run("--check").status).toBe(0);
  });

  it("derives stiffness and damping from the spring constants", () => {
    const { open } = (generate(SWIFT).motion as any).roles;
    expect(open.response).toBe(0.38);
    expect(open.stiffness).toBeCloseTo((2 * Math.PI / 0.38) ** 2, 9);
    expect(open.damping).toBeCloseTo((4 * Math.PI * 0.66) / 0.38, 9);
  });

  it("reads every MotionRole, the accent colour and the island radii", () => {
    const t = generate(SWIFT) as any;
    expect(Object.keys(t.motion.roles)).toHaveLength(9);
    expect(t.palette.accent.hex).toMatch(/^#[0-9a-f]{6}$/);
    expect(t.layout.islandStyle.expanded.bottomLeft).toBe(22);
    expect(t.spacing).toBeNull();
    expect(t.type).toBeNull();
  });

  it("--check fails when MotionTuning.swift drifts (response 0.38 -> 0.39)", () => {
    const root = copyOfSwift();
    expect(run("--check", "--swift-root", root).status).toBe(0);
    const file = join(root, "Notch/MotionTuning.swift");
    const text = readFileSync(file, "utf8");
    expect(text).toContain("response: 0.38");
    writeFileSync(file, text.replace("response: 0.38", "response: 0.39"));
    const result = run("--check", "--swift-root", root);
    expect(result.status).toBe(1);
    expect(result.stderr).toContain("motion.roles.open.response");
  });

  it("--check fails when the JSON is stale", () => {
    const root = copyOfSwift();
    const stale = join(root, "tokens.json");
    const json = JSON.parse(readFileSync(OUT, "utf8"));
    json.palette.level.textPrimary = 0.5;
    writeFileSync(stale, JSON.stringify(json));
    expect(run("--check", "--swift-root", root, "--out", stale).status).toBe(1);
  });

  it("fails loudly on a MotionRole with no spec", () => {
    const root = copyOfSwift();
    const file = join(root, "Notch/MotionTuning.swift");
    writeFileSync(file, readFileSync(file, "utf8").replace(/case contentOut\n\}/, "case contentOut\n    case ghost\n}"));
    const result = run("--check", "--swift-root", root);
    expect(result.status).toBe(1);
    expect(result.stderr).toContain("ghost");
  });

  it("fails when a required source is missing", () => {
    const root = copyOfSwift();
    rmSync(join(root, "Notch/NotchPalette.swift"));
    expect(run("--check", "--swift-root", root).status).toBe(1);
  });

  describe("optional spacing and type sections", () => {
    const spacing = `
import SwiftUI
/// Spacing scale.
enum NotchSpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8.5
    enum Inset {
        static let row: CGFloat = 16
    }
}`;
    const type = `
enum NotchType {
    static let title: CGFloat = 13
    static let design = "rounded"
}`;

    it("parses numbers, strings and nested enums from a snippet", () => {
      expect(parseOptionalEnum(spacing, "NotchSpacing")).toEqual({ xs: 4, sm: 8.5, Inset: { row: 16 } });
      expect(parseOptionalEnum(type, "NotchType")).toEqual({ title: 13, design: "rounded" });
    });

    it("is picked up when the Swift files appear, and --check then enforces them", () => {
      const root = copyOfSwift();
      writeFileSync(join(root, "Notch/NotchSpacing.swift"), spacing);
      writeFileSync(join(root, "Notch/NotchType.swift"), type);
      const t = generate(root) as any;
      expect(t.spacing.Inset.row).toBe(16);
      expect(t.type.design).toBe("rounded");
      // The committed JSON has spacing null, so the new sections are drift until regenerated.
      expect(run("--check", "--swift-root", root).status).toBe(1);
      const out = join(root, "tokens.json");
      expect(run("--swift-root", root, "--out", out).status).toBe(0);
      expect(run("--check", "--swift-root", root, "--out", out).status).toBe(0);
    });
  });
});
