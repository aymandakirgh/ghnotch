// Design-token generator: reads the Swift sources of the Mac app and writes src/tokens.json.
// Plain Node (type stripping), no dependencies. See ARCHITECTURE.md section 2.1.
//
//   node scripts/gen-tokens.ts            write src/tokens.json
//   node scripts/gen-tokens.ts --check    regenerate in memory, exit 1 if the JSON disagrees
//   --swift-root <dir>                    the gh-notch directory (holds Notch/ and Features/)
//   --out <file>                          token file (default src/tokens.json)
//
// The parser matches a few narrow line shapes and fails loudly. No silent defaults.

import { createHash } from "node:crypto";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

type Json = null | boolean | number | string | Json[] | { [key: string]: Json };
type Obj = { [key: string]: Json };

const HERE = dirname(fileURLToPath(import.meta.url));
const DEFAULT_ROOT = resolve(HERE, "../../gh-notch");
const DEFAULT_OUT = resolve(HERE, "../src/tokens.json");

// Required sources, then the optional ones that the polish branch adds (PROGRESS M7).
const FILES = {
  motion: "Notch/MotionTuning.swift",
  palette: "Notch/NotchPalette.swift",
  island: "Notch/IslandGeometry.swift",
  shape: "Notch/IslandShape.swift",
  layout: "Notch/NotchLayout.swift",
  geometry: "Notch/NotchGeometry.swift",
  machine: "Notch/NotchStateMachine.swift",
  notchMotion: "Notch/NotchMotion.swift",
  nowPlaying: "Features/NowPlaying/NowPlayingActivityLogic.swift",
};
const OPTIONAL = {
  spacing: { file: "Notch/NotchSpacing.swift", enumName: "NotchSpacing" },
  type: { file: "Notch/NotchType.swift", enumName: "NotchType" },
};

class GenError extends Error {}

function fail(message: string): never {
  throw new GenError(message);
}

// ---- Swift text helpers -------------------------------------------------------------------

function stripComments(src: string): string {
  return src.replace(/\/\*[\s\S]*?\*\//g, "").replace(/\/\/.*$/gm, "");
}

/** Body between the braces that follow the first match of `header`, braces balanced. */
function block(src: string, header: RegExp, what: string): string {
  const match = header.exec(src);
  if (!match) fail(`${what}: declaration not found`);
  const open = src.indexOf("{", match.index + match[0].length - 1);
  if (open < 0) fail(`${what}: no opening brace`);
  let depth = 0;
  for (let i = open; i < src.length; i++) {
    if (src[i] === "{") depth++;
    else if (src[i] === "}" && --depth === 0) return src.slice(open + 1, i);
  }
  return fail(`${what}: unbalanced braces`);
}

const NUM = String.raw`-?\d+(?:\.\d+)?`;

function num(text: string, what: string): number {
  const value = Number(text);
  if (!Number.isFinite(value)) fail(`${what}: not a number: ${text}`);
  return value;
}

/** Every `static let name: Type = <number>` directly in a body, no duplicates. */
function staticNumbers(body: string, what: string): Record<string, number> {
  const out: Record<string, number> = {};
  const re = new RegExp(String.raw`\bstatic\s+let\s+(\w+)\s*(?::\s*[\w.]+)?\s*=\s*(${NUM})\s*$`, "gm");
  for (const m of body.matchAll(re)) {
    const name = m[1]!;
    if (name in out) fail(`${what}: ${name} is declared twice`);
    out[name] = num(m[2]!, `${what}.${name}`);
  }
  return out;
}

/** The body of a nested `enum|struct|extension` with its own braces cut out, for flat reads. */
function withoutNested(body: string): string {
  let depth = 0;
  let out = "";
  for (const ch of body) {
    if (ch === "{") depth++;
    else if (ch === "}") depth--;
    else if (depth === 0) out += ch;
  }
  return out;
}

function enumCases(body: string, what: string): string[] {
  const cases: string[] = [];
  for (const m of body.matchAll(/^\s*case\s+([\w\s,]+?)\s*$/gm)) {
    for (const name of m[1]!.split(",")) cases.push(name.trim());
  }
  if (cases.length === 0) fail(`${what}: no cases`);
  return cases;
}

/** `case .role: return Ctor(label: n, label: n)` lines, one per role, exactly the role set. */
function perRole(
  body: string,
  roles: string[],
  ctor: string,
  labels: string[],
  what: string,
): Record<string, Record<string, number>> {
  const out: Record<string, Record<string, number>> = {};
  const args = labels.map((l) => String.raw`${l}:\s*(${NUM})`).join(String.raw`\s*,\s*`);
  const re = new RegExp(String.raw`case\s+\.(\w+)\s*:\s*return\s+${ctor}\(\s*${args}\s*\)`, "g");
  for (const m of body.matchAll(re)) {
    const role = m[1]!;
    if (role in out) fail(`${what}: role ${role} has two specs`);
    out[role] = Object.fromEntries(labels.map((l, i) => [l, num(m[i + 2]!, `${what}.${role}.${l}`)]));
  }
  for (const role of roles) if (!(role in out)) fail(`${what}: role ${role} has no spec`);
  for (const role of Object.keys(out)) if (!roles.includes(role)) fail(`${what}: spec for unknown role ${role}`);
  return out;
}

// ---- Colour -------------------------------------------------------------------------------

/** HSB (all 0...1) to sRGB hex, the conversion SwiftUI's `Color(hue:saturation:brightness:)` uses. */
function hsbToHex(h: number, s: number, v: number): string {
  const f = (n: number) => {
    const k = (n + h * 6) % 6;
    return v - v * s * Math.max(0, Math.min(k, 4 - k, 1));
  };
  const byte = (x: number) => Math.round(x * 255).toString(16).padStart(2, "0");
  return `#${byte(f(5))}${byte(f(3))}${byte(f(1))}`;
}

// ---- Sections -----------------------------------------------------------------------------

function parseMotion(raw: string): Obj {
  const src = stripComments(raw);
  const roles = enumCases(block(src, /enum\s+MotionRole\b[^{]*\{/, "MotionRole"), "MotionRole");

  const tuning = block(src, /enum\s+MotionTuning\b[^{]*\{/, "MotionTuning");
  const specs = perRole(tuning, roles, "SpringSpec", ["response", "dampingFraction"], "MotionTuning.spec");
  const springs: Obj = {};
  for (const role of roles) {
    const { response, dampingFraction } = specs[role]!;
    const omega = (2 * Math.PI) / response!;
    springs[role] = {
      response: response!,
      dampingFraction: dampingFraction!,
      stiffness: omega * omega,
      damping: (4 * Math.PI * dampingFraction!) / response!,
    };
  }

  const targetsBody = block(src, /enum\s+MotionTargets\b[^{]*\{/, "MotionTargets");
  const targets = perRole(
    targetsBody,
    roles,
    "RoleTarget",
    ["overshootMin", "overshootMax", "settleMax"],
    "MotionTargets.target",
  );
  const bandNums = staticNumbers(withoutNested(targetsBody), "MotionTargets");
  if (!("band" in bandNums)) fail("MotionTargets.band not found");
  const range = new RegExp(String.raw`static\s+let\s+contentDelayRange[^=]*=\s*(${NUM})\s*\.\.\.\s*(${NUM})`).exec(
    targetsBody,
  );
  if (!range) fail("MotionTargets.contentDelayRange not found");

  const tuningNumbers = staticNumbers(withoutNested(tuning), "MotionTuning");
  if (Object.keys(tuningNumbers).length === 0) fail("MotionTuning: no static lets read");

  return {
    roles: springs,
    tuning: tuningNumbers,
    targets: targets as unknown as Obj,
    band: bandNums.band!,
    contentDelayRange: [num(range[1]!, "contentDelayRange"), num(range[2]!, "contentDelayRange")],
  };
}

function parsePalette(raw: string): Obj {
  const src = stripComments(raw);
  const level = staticNumbers(block(src, /enum\s+Level\b[^{]*\{/, "NotchPalette.Level"), "NotchPalette.Level");
  if (Object.keys(level).length === 0) fail("NotchPalette.Level: no values read");
  const accentBody = block(src, /enum\s+Accent\b[^{]*\{/, "NotchPalette.Accent");
  const a = staticNumbers(accentBody, "NotchPalette.Accent");
  for (const key of ["hue", "saturation", "brightness", "coreSaturation"]) {
    if (!(key in a)) fail(`NotchPalette.Accent.${key} not found`);
  }

  const stroke = new RegExp(
    String.raw`static\s+var\s+islandStroke[^=]*\{\s*\[\s*white\((${NUM})\)\s*,\s*(\w+)\s*\]\s*\}`,
  ).exec(src);
  if (!stroke) fail("NotchPalette.islandStroke: expected `[white(<n>), <level>]`");
  const toLevel = stroke[2]!;
  if (!(toLevel in level)) fail(`NotchPalette.islandStroke: unknown level ${toLevel}`);

  return {
    level,
    accent: {
      ...a,
      hex: hsbToHex(a.hue!, a.saturation!, a.brightness!),
      coreHex: hsbToHex(a.hue!, a.coreSaturation!, a.brightness!),
    },
    islandStroke: { fromWhiteAlpha: num(stroke[1]!, "islandStroke"), toWhiteAlpha: level[toLevel]!, toLevel },
  };
}

function parseLayout(files: Record<keyof typeof FILES, string>): Obj {
  // NotchLayout.Metrics holds `var name: CGFloat = n` defaults.
  const metricsBody = block(stripComments(files.layout), /struct\s+Metrics\b[^{]*\{/, "NotchLayout.Metrics");
  const metrics: Record<string, number> = {};
  for (const m of metricsBody.matchAll(new RegExp(String.raw`^\s*var\s+(\w+)\s*:\s*[\w.]+\s*=\s*(${NUM})\s*$`, "gm"))) {
    if (m[1]! in metrics) fail(`NotchLayout.Metrics: ${m[1]} is declared twice`);
    metrics[m[1]!] = num(m[2]!, `Metrics.${m[1]}`);
  }
  if (Object.keys(metrics).length === 0) fail("NotchLayout.Metrics: no defaults read");

  const geo = stripComments(files.geometry);
  const fb = (name: string) => {
    const m = new RegExp(String.raw`static\s+let\s+${name}\s*:\s*CGFloat\s*=\s*(${NUM})`).exec(geo);
    if (!m) fail(`NotchGeometry.${name} not found`);
    return num(m[1]!, name);
  };

  const styleRe = new RegExp(
    String.raw`static\s+let\s+(\w+)\s*=\s*Style\(\s*topLeft:\s*(${NUM}),\s*topRight:\s*(${NUM}),\s*bottomLeft:\s*(${NUM}),\s*bottomRight:\s*(${NUM}),\s*shoulder:\s*(${NUM})\s*\)`,
    "g",
  );
  const styles: Obj = {};
  for (const m of stripComments(files.island).matchAll(styleRe)) {
    if (m[1]! in styles) fail(`IslandGeometry.Style.${m[1]} is declared twice`);
    styles[m[1]!] = {
      topLeft: num(m[2]!, "style"),
      topRight: num(m[3]!, "style"),
      bottomLeft: num(m[4]!, "style"),
      bottomRight: num(m[5]!, "style"),
      shoulder: num(m[6]!, "style"),
    };
  }
  for (const state of ["collapsed", "transient", "expanded"]) {
    if (!(state in styles)) fail(`IslandGeometry.Style.${state} not found`);
  }

  const smooth = new RegExp(String.raw`static\s+let\s+smoothing\s*:\s*CGFloat\s*=\s*(${NUM})`).exec(
    stripComments(files.shape),
  );
  if (!smooth) fail("IslandShape.smoothing not found");

  return {
    metrics,
    fallbackWidth: fb("fallbackWidth"),
    fallbackHeight: fb("fallbackHeight"),
    islandStyle: styles,
    smoothing: num(smooth[1]!, "smoothing"),
  };
}

function parseTiming(files: Record<keyof typeof FILES, string>): Obj {
  const body = block(stripComments(files.machine), /struct\s+TransientDurations\b[^{]*\{/, "TransientDurations");
  const transient: Record<string, number> = {};
  for (const m of body.matchAll(new RegExp(String.raw`^\s*var\s+(\w+)\s*:\s*TimeInterval\s*=\s*(${NUM})\s*$`, "gm"))) {
    transient[m[1]!] = num(m[2]!, `TransientDurations.${m[1]}`);
  }
  for (const key of ["peek", "hud", "activity"]) if (!(key in transient)) fail(`TransientDurations.${key} not found`);

  const np = staticNumbers(stripComments(files.nowPlaying), "NowPlayingActivityLogic");
  for (const key of ["peekDuration", "pausedRetractDelay"]) if (!(key in np)) fail(`NowPlaying ${key} not found`);

  const dwell = new RegExp(String.raw`static\s+let\s+defaultHoverDwell\s*:\s*TimeInterval\s*=\s*(${NUM})`).exec(
    stripComments(files.notchMotion),
  );
  if (!dwell) fail("NotchMotion.defaultHoverDwell not found");

  return {
    transient,
    nowPlaying: { peekDuration: np.peekDuration!, pausedRetractDelay: np.pausedRetractDelay! },
    hoverDwell: num(dwell[1]!, "defaultHoverDwell"),
  };
}

/** Optional section: every numeric or string `static let` in the named enum, nested enums as objects. */
export function parseOptionalEnum(raw: string, enumName: string): Obj {
  const body = block(stripComments(raw), new RegExp(String.raw`enum\s+${enumName}\b[^{]*\{`), enumName);
  return readTokenBody(body, enumName);
}

function readTokenBody(body: string, what: string): Obj {
  const out: Obj = {};
  const put = (name: string, value: Json) => {
    if (name in out) fail(`${what}: ${name} is declared twice`);
    out[name] = value;
  };
  const flat = withoutNested(body);
  const re = new RegExp(
    String.raw`\bstatic\s+let\s+(\w+)\s*(?::\s*[\w.]+)?\s*=\s*(?:(${NUM})|"([^"]*)")\s*$`,
    "gm",
  );
  for (const m of flat.matchAll(re)) put(m[1]!, m[2] !== undefined ? num(m[2], `${what}.${m[1]}`) : m[3]!);
  // Nested `enum Name { ... }` or `struct Name { ... }` become sub-objects.
  const nested = /\b(?:enum|struct)\s+(\w+)\b[^{]*\{/g;
  let at = 0;
  while (true) {
    nested.lastIndex = at;
    const m = nested.exec(body);
    if (!m) break;
    const open = m.index + m[0].length - 1;
    let depth = 0;
    let end = open;
    for (; end < body.length; end++) {
      if (body[end] === "{") depth++;
      else if (body[end] === "}" && --depth === 0) break;
    }
    put(m[1]!, readTokenBody(body.slice(open + 1, end), `${what}.${m[1]}`));
    at = end + 1;
  }
  return out;
}

// ---- Generate and compare -----------------------------------------------------------------

export function generate(swiftRoot: string): Obj {
  const sources: Record<string, string> = {};
  const read = (rel: string): string => {
    const path = join(swiftRoot, rel);
    if (!existsSync(path)) fail(`missing Swift source: ${path}`);
    return readFileSync(path, "utf8");
  };
  const files = {} as Record<keyof typeof FILES, string>;
  for (const [key, rel] of Object.entries(FILES)) {
    files[key as keyof typeof FILES] = read(rel);
    sources[rel] = files[key as keyof typeof FILES];
  }

  const optional: Obj = {};
  for (const [key, { file, enumName }] of Object.entries(OPTIONAL)) {
    if (existsSync(join(swiftRoot, file))) {
      const text = read(file);
      sources[file] = text;
      optional[key] = parseOptionalEnum(text, enumName);
    } else {
      optional[key] = null;
    }
  }

  const source: Obj = {};
  for (const rel of Object.keys(sources).sort()) {
    source[rel] = createHash("sha256").update(sources[rel]!).digest("hex");
  }

  return {
    motion: parseMotion(files.motion),
    palette: parsePalette(files.palette),
    layout: parseLayout(files),
    timing: parseTiming(files),
    spacing: optional.spacing!,
    type: optional.type!,
    source,
  };
}

/** Paths where two JSON values differ. `source` hashes are left out: values are what drift. */
export function diff(expected: Json, actual: Json, path = ""): string[] {
  if (expected === actual) return [];
  const isObj = (v: Json): v is Obj | Json[] => typeof v === "object" && v !== null;
  if (!isObj(expected) || !isObj(actual) || Array.isArray(expected) !== Array.isArray(actual)) {
    return [`${path || "<root>"}: ${JSON.stringify(expected)} (generated) vs ${JSON.stringify(actual)} (file)`];
  }
  const keys = new Set([...Object.keys(expected), ...Object.keys(actual)]);
  const out: string[] = [];
  for (const key of keys) {
    if (path === "" && key === "source") continue;
    const e = (expected as Obj)[key];
    const a = (actual as Obj)[key];
    const here = path ? `${path}.${key}` : key;
    if (e === undefined || a === undefined) out.push(`${here}: present only in ${e === undefined ? "file" : "generated"}`);
    else out.push(...diff(e, a, here));
  }
  return out;
}

function main(argv: string[]): number {
  const flag = (name: string, fallback: string): string => {
    const i = argv.indexOf(name);
    if (i < 0) return fallback;
    const value = argv[i + 1];
    if (!value) fail(`${name} needs a value`);
    return resolve(value);
  };
  const root = flag("--swift-root", DEFAULT_ROOT);
  const out = flag("--out", DEFAULT_OUT);
  const generated = generate(root);

  if (argv.includes("--check")) {
    if (!existsSync(out)) {
      console.error(`gen-tokens: ${out} does not exist; run without --check`);
      return 1;
    }
    const differences = diff(generated, JSON.parse(readFileSync(out, "utf8")) as Json);
    if (differences.length > 0) {
      console.error(`gen-tokens: tokens.json has drifted from the Swift sources (${differences.length} differences):`);
      for (const line of differences) console.error(`  ${line}`);
      console.error("run `pnpm tokens` or `node scripts/gen-tokens.ts` and commit the result");
      return 1;
    }
    console.log(`gen-tokens: ok, ${out} matches ${Object.keys(generated.source as Obj).length} Swift files`);
    return 0;
  }

  writeFileSync(out, `${JSON.stringify(generated, null, 2)}\n`);
  console.log(`gen-tokens: wrote ${out}`);
  return 0;
}

if (import.meta.main) {
  try {
    process.exit(main(process.argv.slice(2)));
  } catch (error) {
    if (!(error instanceof GenError)) throw error;
    console.error(`gen-tokens: ${error.message}`);
    process.exit(1);
  }
}
