import { describe, expect, it } from "vitest";
import { endpointProblem, PRESETS, presetFor } from "./presets";

describe("endpoint presets", () => {
  it("recognises each preset by its base URL, ignoring a trailing slash and case", () => {
    for (const preset of PRESETS.filter((p) => p.id !== "custom")) {
      expect(presetFor(preset.baseURL)).toBe(preset.id);
      expect(presetFor(`${preset.baseURL.toUpperCase()}/`)).toBe(preset.id);
    }
  });

  it("treats everything else, including empty, as custom", () => {
    expect(presetFor("")).toBe("custom");
    expect(presetFor("https://proxy.example.test/v1")).toBe("custom");
  });

  it("accepts empty and http(s) addresses, rejects the rest", () => {
    expect(endpointProblem("")).toBeNull();
    expect(endpointProblem("  http://localhost:11434/v1 ")).toBeNull();
    expect(endpointProblem("https://api.openai.com/v1")).toBeNull();
    expect(endpointProblem("localhost:11434")).not.toBeNull();
    expect(endpointProblem("ftp://example.test")).not.toBeNull();
    expect(endpointProblem("not a url")).not.toBeNull();
  });
});
