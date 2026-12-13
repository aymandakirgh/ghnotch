import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { isTauri, tauriIpc, type Ipc } from "./ipc";
import { SettingsApp } from "./settings/SettingsApp";

async function start(): Promise<void> {
  let ipc: Ipc = tauriIpc;
  if (!isTauri()) {
    // `pnpm dev` in a browser: settings.html runs against the mock, scenarios from the query string.
    const { createMockIpc, scenarioFromQuery } = await import("./ipc.mock");
    const scenario = scenarioFromQuery(location.search, navigator.language);
    ipc = createMockIpc(scenario, undefined, { endpointSet: scenario.endpointSet, keystore: scenario.keystore, keySet: scenario.keySet });
  }
  createRoot(document.getElementById("root")!).render(
    <StrictMode>
      <SettingsApp ipc={ipc} />
    </StrictMode>,
  );
}

void start();
