import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { isTauri, tauriIpc, type Ipc } from "./ipc";
import { Island } from "./ui/Island";
import { COLLAPSED, EXPANDED } from "./state";

const root = createRoot(document.getElementById("root")!);

async function start(): Promise<void> {
  if (isTauri()) {
    root.render(<StrictMode><Island ipc={tauriIpc} locale={navigator.language} /></StrictMode>);
    return;
  }
  // `pnpm dev` in a browser: scenarios from the query string, no Tauri.
  const { createMockIpc, scenarioFromQuery } = await import("./ipc.mock");
  const scenario = scenarioFromQuery(location.search, navigator.language);
  const ipc: Ipc = createMockIpc(scenario);
  root.render(
    <StrictMode>
      <Island
        ipc={ipc}
        locale={scenario.locale}
        hourCycle={scenario.hourCycle}
        initialState={scenario.hold === "expanded" ? EXPANDED : COLLAPSED}
        {...(scenario.now ? { now: scenario.now } : {})}
      />
    </StrictMode>,
  );
}

void start();
