import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { CommandParser, HELP_TEXT } from "./parser";

const fixture = JSON.parse(
  readFileSync(new URL("../../fixtures/commands.json", import.meta.url), "utf8"),
) as {
  helpText: string;
  cases: { input: string; output: string | null; handledLocally: boolean | null }[];
};

describe("CommandParser on the Swift fixture", () => {
  const parser = new CommandParser();
  it("help text is the Swift one", () => {
    expect(HELP_TEXT).toBe(fixture.helpText);
  });
  it("has the cases it claims", () => {
    expect(fixture.cases.length).toBeGreaterThan(250);
  });
  it.each(fixture.cases.map((c, i) => [i, c.input, c] as const))("#%i %j", (_i, input, c) => {
    const got = parser.parse(input);
    if (c.output === null) {
      expect(got).toBeNull();
    } else {
      expect(got).toEqual({ output: c.output, handledLocally: c.handledLocally });
    }
  });
});

describe("date, time and now (outside the fixtures: clock and locale)", () => {
  const now = () => new Date(Date.UTC(2026, 11, 13, 15, 4, 0));
  const parser = new CommandParser({ now, locale: "en-US", timeZone: "UTC" });
  // ICU 72+ puts U+202F before PM; compare with every space folded.
  const flat = (text: string | undefined) => text?.replace(/\s/g, " ");

  it("formats medium date and short time", () => {
    for (const word of ["date", "time", "now", "DATE", " Now "]) {
      const got = parser.parse(word);
      expect(got?.handledLocally).toBe(true);
      expect(flat(got?.output)).toBe("Dec 13, 2026, 3:04 PM");
    }
  });
  it("follows the locale", () => {
    const it = new CommandParser({ now, locale: "it-IT", timeZone: "Europe/Rome" });
    expect(flat(it.parse("date")?.output)).toBe("13 dic 2026, 16:04");
  });
  it("leaves near misses to the AI endpoint", () => {
    expect(parser.parse("date2")?.handledLocally).toBe(false);
  });
});
