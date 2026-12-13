import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { evaluate } from "./arithmetic";

const fixture = JSON.parse(
  readFileSync(new URL("../../fixtures/arithmetic.json", import.meta.url), "utf8"),
) as { cases: { input: string; expected: number | null }[] };

describe("ArithmeticEvaluator on the Swift fixture", () => {
  it("has the cases it claims", () => {
    expect(fixture.cases.length).toBeGreaterThan(100);
  });
  it.each(fixture.cases.map((c, i) => [i, c.input, c.expected] as const))(
    "#%i %j",
    (_i, input, expected) => {
      const got = evaluate(input);
      // Object.is keeps -0 and 0 apart, as the fixture does.
      expect(Object.is(got, expected)).toBe(true);
    },
  );
});
