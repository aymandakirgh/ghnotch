// The Settings window (slice A9): endpoint, key, history, display, startup, cover art and Quit.
// Every control is a native input with a label, so the keyboard and screen readers work without
// extra code. Toggles save at once; the endpoint and the key have their own buttons.
import { useEffect, useId, useRef, useState, type CSSProperties, type FormEvent, type ReactNode } from "react";
import type { AppSettings, DisplayChoice, Ipc, SecretStatus } from "../ipc";
import { palette } from "../tokens";
import { bodyLineHeight, controlRadius, fontStack, labelTracking, scale, spacing, typeScale } from "../ui/spacing.provisional";
import { endpointProblem, PRESETS, presetFor, type PresetId } from "./presets";
import "./settings.css";

export interface SettingsAppProps {
  ipc: Ipc;
}

const px = (value: number): string => `${value}px`;

const rootVars = {
  "--font": fontStack,
  "--body": px(typeScale.body.size),
  "--callout": px(typeScale.callout.size),
  "--label-size": px(typeScale.label.size),
  "--tracking": px(labelTracking),
  "--window": px(scale.xl),
  "--section": px(spacing.section),
  "--header": px(spacing.header),
  "--row": px(spacing.row),
  "--line": px(spacing.line),
  "--inline": px(spacing.inline),
  "--group": px(spacing.group),
  "--control-h": px(spacing.controlH),
  "--control-v": px(spacing.controlV),
  "--radius": px(controlRadius),
  "--accent-dark": palette.accent.hex,
  lineHeight: bodyLineHeight,
} as CSSProperties;

function Section({ title, children }: { title: string; children: ReactNode }) {
  const id = useId();
  return (
    <section className="section" aria-labelledby={id}>
      <h2 className="section-title" id={id}>{title}</h2>
      {children}
    </section>
  );
}

interface ToggleProps {
  label: string;
  hint: string;
  checked: boolean;
  disabled?: boolean;
  onChange: (value: boolean) => void;
}

function Toggle({ label, hint, checked, disabled = false, onChange }: ToggleProps) {
  const id = useId();
  return (
    <div className="row">
      <div className="row-text">
        <label className="label" htmlFor={id}>{label}</label>
        <p className="hint" id={`${id}-hint`}>{hint}</p>
      </div>
      <input
        id={id}
        className="switch"
        type="checkbox"
        role="switch"
        checked={checked}
        disabled={disabled}
        aria-describedby={`${id}-hint`}
        onChange={(event) => onChange(event.target.checked)}
      />
    </div>
  );
}

interface ChoiceProps {
  name: string;
  value: string;
  label: string;
  checked: boolean;
  disabled?: boolean;
  describedBy?: string;
  onSelect: () => void;
}

function Choice({ name, value, label, checked, disabled = false, describedBy, onSelect }: ChoiceProps) {
  return (
    <label className="choice">
      <input type="radio" name={name} value={value} checked={checked} disabled={disabled} aria-describedby={describedBy} onChange={onSelect} />
      <span className="choice-face">{label}</span>
    </label>
  );
}

function keyLine(status: SecretStatus | null): { text: string; warn: boolean } {
  if (!status) return { text: "Checking the key.", warn: false };
  if (status.present && status.remembered) return { text: "A key is set and kept in your system's credential store.", warn: false };
  if (status.present) return { text: "A key is set for this session. It is not remembered after restart.", warn: true };
  if (!status.storeAvailable) return { text: "No key set. This system has no credential store (Secret Service), so a key is not remembered after restart.", warn: true };
  return { text: "No key set.", warn: false };
}

export function SettingsApp({ ipc }: SettingsAppProps) {
  const [settings, setSettings] = useState<AppSettings | null>(null);
  const [secret, setSecret] = useState<SecretStatus | null>(null);
  const [baseURL, setBaseURL] = useState("");
  const [model, setModel] = useState("");
  const [customChosen, setCustomChosen] = useState(false);
  const [keyDraft, setKeyDraft] = useState("");
  const [status, setStatus] = useState<{ text: string; warn: boolean }>({ text: "", warn: false });
  const modelRef = useRef<HTMLInputElement>(null);
  const urlId = useId();
  const modelId = useId();
  const urlHint = useId();
  const keyId = useId();
  const keyHint = useId();
  const displayHint = useId();

  useEffect(() => {
    let live = true;
    void Promise.all([ipc.getSettings(), ipc.secretStatus()]).then(([loaded, key]) => {
      if (!live) return;
      setSettings(loaded);
      setBaseURL(loaded.endpoint.baseURL);
      setModel(loaded.endpoint.model);
      setSecret(key);
    });
    return () => {
      live = false;
    };
  }, [ipc]);

  if (!settings) return <div style={rootVars} aria-busy="true" />;

  const say = (text: string, warn = false): void => setStatus({ text, warn });

  /** Saves `next`; the shell answers with what it stored (autostart may come back off). */
  const save = async (next: AppSettings, saved: string): Promise<AppSettings | null> => {
    try {
      const stored = await ipc.setSettings(next);
      setSettings(stored);
      if (stored.autostart !== next.autostart) say("The system did not allow a startup entry. Startup stays off.", true);
      else say(saved);
      return stored;
    } catch {
      say("Could not save. Nothing was changed.", true);
      return null;
    }
  };

  const choice: PresetId = customChosen ? "custom" : presetFor(baseURL);
  const problem = endpointProblem(baseURL);
  const dirty = baseURL.trim() !== settings.endpoint.baseURL || model.trim() !== settings.endpoint.model;

  const pick = (id: PresetId): void => {
    const preset = PRESETS.find((p) => p.id === id);
    if (!preset) return;
    setCustomChosen(id === "custom");
    if (id === "custom") return;
    setBaseURL(preset.baseURL);
    setModel(preset.model);
    // LM Studio has no fixed model name: the field is where the user types the one it shows.
    if (preset.model === "") requestAnimationFrame(() => modelRef.current?.focus());
  };

  const submitEndpoint = (event: FormEvent): void => {
    event.preventDefault();
    if (problem || !dirty) return;
    void save({ ...settings, endpoint: { baseURL: baseURL.trim(), model: model.trim() } }, "Endpoint saved.");
  };

  const submitKey = (event: FormEvent): void => {
    event.preventDefault();
    if (keyDraft.trim() === "") return;
    void ipc.secretSet(keyDraft).then((next) => {
      setSecret(next);
      setKeyDraft("");
      say(next.remembered ? "Key saved." : "Key set for this session only.", !next.remembered);
    });
  };

  const clearKey = (): void => {
    void ipc.secretClear().then((next) => {
      setSecret(next);
      setKeyDraft("");
      say("Key cleared.");
    });
  };

  const setHistory = (enabled: boolean): void => {
    void save({ ...settings, historyEnabled: enabled }, enabled ? "History on. It starts empty." : "History off. Everything saved was forgotten.");
  };

  const clearHistory = (): void => {
    void ipc.clearHistory().then(() => say("History forgotten."));
  };

  const setDisplay = (display: DisplayChoice): void => void save({ ...settings, display }, "Display saved.");

  const key = keyLine(secret);

  return (
    <main className="page" style={rootVars} aria-label="gh-notch settings">
      <Section title="AI endpoint">
        <form className="stack" onSubmit={submitEndpoint} noValidate>
          <div role="radiogroup" aria-label="Endpoint preset" className="choices">
            {PRESETS.map((preset) => (
              <Choice key={preset.id} name="preset" value={preset.id} label={preset.name} checked={choice === preset.id} onSelect={() => pick(preset.id)} />
            ))}
          </div>
          <div>
            <label className="label" htmlFor={urlId}>Endpoint URL</label>
            <input
              id={urlId}
              className="field"
              type="url"
              inputMode="url"
              autoComplete="off"
              spellCheck={false}
              placeholder="https://api.openai.com/v1"
              value={baseURL}
              aria-invalid={problem !== null}
              aria-describedby={urlHint}
              onChange={(event) => setBaseURL(event.target.value)}
              style={{ marginTop: spacing.row }}
            />
            <p className={problem ? "hint error" : "hint"} id={urlHint}>
              {problem ?? "Any OpenAI-compatible address. Questions that are not a local command go only to it. Leave it empty to use only the local commands."}
            </p>
          </div>
          <div>
            <label className="label" htmlFor={modelId}>Model</label>
            <input
              id={modelId}
              ref={modelRef}
              className="field"
              type="text"
              autoComplete="off"
              spellCheck={false}
              placeholder={choice === "lmstudio" ? "The name LM Studio shows" : "gpt-4o-mini"}
              value={model}
              onChange={(event) => setModel(event.target.value)}
              style={{ marginTop: spacing.row }}
            />
          </div>
          <div className="actions">
            <button type="submit" className="btn primary" disabled={problem !== null || !dirty}>Save endpoint</button>
          </div>
        </form>
      </Section>

      <Section title="API key">
        <form className="stack" onSubmit={submitKey}>
          <div>
            <label className="label" htmlFor={keyId}>Key</label>
            <input
              id={keyId}
              className="field"
              type="password"
              autoComplete="off"
              spellCheck={false}
              placeholder={secret?.present ? "Enter a new key to replace it" : "Paste a key"}
              value={keyDraft}
              aria-describedby={keyHint}
              onChange={(event) => setKeyDraft(event.target.value)}
              style={{ marginTop: spacing.row }}
            />
            <p className={key.warn ? "hint warn" : "hint"} id={keyHint} role="status">{key.text}</p>
          </div>
          <div className="actions">
            <button type="submit" className="btn primary" disabled={keyDraft.trim() === ""}>Set key</button>
            <button type="button" className="btn" disabled={!secret?.present} onClick={clearKey}>Clear key</button>
          </div>
        </form>
      </Section>

      <Section title="History">
        <Toggle
          label="Remember commands"
          hint="Lets the Up and Down keys recall what you typed. Turn it off and every saved command is forgotten at once, in every window. Turn it on again and the list starts empty."
          checked={settings.historyEnabled}
          onChange={setHistory}
        />
        <div className="actions" style={{ marginTop: spacing.header }}>
          <button type="button" className="btn" disabled={!settings.historyEnabled} onClick={clearHistory}>Clear history now</button>
        </div>
      </Section>

      <Section title="Display">
        <div role="radiogroup" aria-label="Show the island on" aria-describedby={displayHint} className="choices">
          <Choice name="display" value="primaryOnly" label="Primary display" checked={settings.display === "primaryOnly"} onSelect={() => setDisplay("primaryOnly")} />
          <Choice name="display" value="all" label="All displays" checked={settings.display === "all"} disabled describedBy={displayHint} onSelect={() => setDisplay("all")} />
        </div>
        <p className="hint" id={displayHint}>The island stays on the primary display for now. Showing it on every display comes later.</p>
      </Section>

      <Section title="General">
        <Toggle
          label="Start gh-notch when I sign in"
          hint="Off by default. When on, the system starts gh-notch for you at sign-in."
          checked={settings.autostart}
          onChange={(autostart) => void save({ ...settings, autostart }, autostart ? "gh-notch will start at sign-in." : "gh-notch will not start at sign-in.")}
        />
        <Toggle
          label="Show cover art from the web"
          hint="Off by default. Some players link their cover art online; turning this on lets gh-notch fetch it. Until then it only talks to your AI endpoint."
          checked={settings.remoteCoverArt}
          onChange={(remoteCoverArt) => void save({ ...settings, remoteCoverArt }, remoteCoverArt ? "Web cover art on." : "Web cover art off.")}
        />
      </Section>

      <div className="footer">
        <div className={status.warn ? "status warn" : "status"} role="status" aria-live="polite">{status.text}</div>
        <button type="button" className="btn" onClick={() => void ipc.quit()}>Quit gh-notch</button>
      </div>
    </main>
  );
}
