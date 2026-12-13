// The command bar's view-model, built once against the shell: parser on the injected clock,
// history mirrored from Rust, settings read when the panel opens.
import { useEffect, useRef, useState } from "react";
import { CommandBarViewModel, CommandHistoryStore, CommandParser } from "../command";
import { MS_PER_SECOND } from "../state/constants";
import type { AppSettings, Ipc } from "../ipc";

const NO_SETTINGS: AppSettings = {
  endpoint: { baseURL: "", model: "" },
  historyEnabled: true,
  display: "primaryOnly",
  autostart: false,
  remoteCoverArt: false,
};

export interface CommandBarModel {
  vm: CommandBarViewModel | null;
  settings: AppSettings;
}

export function useCommandBarModel(ipc: Ipc, locale: string, now: () => Date, expanded: boolean): CommandBarModel {
  const [settings, setSettings] = useState<AppSettings>(NO_SETTINGS);
  const settingsRef = useRef(settings);
  settingsRef.current = settings;
  const [vm, setVm] = useState<CommandBarViewModel | null>(null);
  const nowRef = useRef(now);
  nowRef.current = now;

  const refresh = (): void => void ipc.getSettings().then(setSettings).catch(() => undefined);
  // The Settings window can change the endpoint or the history toggle while the island is closed.
  useEffect(refresh, [ipc, expanded]);

  useEffect(() => {
    let live = true;
    let off: (() => void) | undefined;
    void (async () => {
      const [storage, loaded] = await Promise.all([ipc.openHistory(), ipc.getSettings().catch(() => NO_SETTINGS)]);
      if (!live) return;
      setSettings(loaded);
      const history = new CommandHistoryStore(storage, loaded.historyEnabled);
      const created = new CommandBarViewModel({
        parser: new CommandParser({ now: () => nowRef.current(), locale }),
        history,
        ipc: ipc.ai,
        settings: () => ({
          persistHistory: settingsRef.current.historyEnabled,
          canDispatchRemotely: settingsRef.current.endpoint.baseURL.trim() !== "",
        }),
        clock: () => performance.now() / MS_PER_SECOND,
      });
      const unlisten = await ipc.onHistoryForgotten(() => {
        storage.forgotten();
        created.historyForgotten();
        refresh();
      });
      if (!live) {
        unlisten();
        return;
      }
      off = unlisten;
      setVm(created);
    })();
    return () => {
      live = false;
      off?.();
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ipc, locale]);

  return { vm, settings };
}
