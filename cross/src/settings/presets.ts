// The endpoint presets Settings offers. OpenAI and Ollama are the two `ghn-core` knows
// (`settings::presets`); LM Studio and Custom are only choices in this window: they save the same
// two fields (base URL and model).

export type PresetId = "openai" | "ollama" | "lmstudio" | "custom";

export interface EndpointPreset {
  id: PresetId;
  name: string;
  baseURL: string;
  /** Empty for LM Studio: it serves whatever model is loaded, under the name it shows. */
  model: string;
}

export const PRESETS: readonly EndpointPreset[] = [
  { id: "openai", name: "OpenAI", baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini" },
  { id: "ollama", name: "Ollama (local)", baseURL: "http://localhost:11434/v1", model: "llama3" },
  { id: "lmstudio", name: "LM Studio (local)", baseURL: "http://localhost:1234/v1", model: "" },
  { id: "custom", name: "Custom", baseURL: "", model: "" },
];

const normalise = (url: string): string => url.trim().replace(/\/+$/, "").toLowerCase();

/** Which preset a saved base URL belongs to; anything else is Custom (including empty). */
export function presetFor(baseURL: string): PresetId {
  const wanted = normalise(baseURL);
  const found = PRESETS.find((preset) => preset.id !== "custom" && normalise(preset.baseURL) === wanted);
  return found?.id ?? "custom";
}

/** A base URL the shell can use: empty (local commands only) or an http(s) address with a host. */
export function endpointProblem(baseURL: string): string | null {
  const url = baseURL.trim();
  if (url === "") return null;
  try {
    const parsed = new URL(url);
    if ((parsed.protocol === "http:" || parsed.protocol === "https:") && parsed.hostname !== "") return null;
  } catch {
    // falls through to the message
  }
  return "Use a full address that starts with http:// or https://.";
}
