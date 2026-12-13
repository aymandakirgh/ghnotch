import { useEffect, useState } from "react";
import type { Ipc } from "../ipc";
import { NO_BATTERY, type BatterySnapshot } from "./types";

/** Battery from IPC: one read, then pushes. Hidden (hasBattery false) until the first answer. */
export function useBattery(ipc: Ipc, initial: BatterySnapshot = NO_BATTERY): BatterySnapshot {
  const [battery, setBattery] = useState<BatterySnapshot>(initial);
  useEffect(() => {
    let live = true;
    let unlisten: (() => void) | undefined;
    void ipc.getBattery().then((value) => live && setBattery(value)).catch(() => undefined);
    void ipc.onBattery((value) => live && setBattery(value)).then((off) => {
      if (live) unlisten = off;
      else off();
    });
    return () => {
      live = false;
      unlisten?.();
    };
  }, [ipc]);
  return battery;
}
