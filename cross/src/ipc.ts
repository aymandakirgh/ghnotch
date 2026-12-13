// Typed wrapper over the shell's commands and events. The contract below is what src-tauri's
// commands/{battery,env,window}.rs must expose (A5); the browser gets ipc.mock.ts instead.
//
// Commands (camelCase payloads):
//   battery_get() -> BatterySnapshot             a11y_get() -> A11yFlags
//   work_area_get() -> Size                      window_set_island_rect({ rect, expanded, pinned })
//   window_set_focusable({ focusable })
// Events: ghn://battery (BatterySnapshot), ghn://a11y (A11yFlags), ghn://collapse (click-away
// seen by the native poll).
import { invoke, isTauri } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import type { A11yFlags } from "./a11y";
import type { BatterySnapshot } from "./battery/types";

export interface Size {
  width: number;
  height: number;
}

export interface Rect extends Size {
  x: number;
  y: number;
}

export type Unlisten = () => void;

export interface Ipc {
  getBattery(): Promise<BatterySnapshot>;
  onBattery(handler: (battery: BatterySnapshot) => void): Promise<Unlisten>;
  getA11y(): Promise<A11yFlags>;
  onA11y(handler: (flags: A11yFlags) => void): Promise<Unlisten>;
  /** Work area of the display hosting the island, CSS px. */
  getWorkArea(): Promise<Size>;
  /** The drawn island, in window CSS px: the shell uses it for click-through and click-away. */
  setIslandRect(rect: Rect, expanded: boolean, pinned: boolean): Promise<void>;
  /** The window is non-focusable until the island is clicked (never steal focus). */
  setFocusable(focusable: boolean): Promise<void>;
  /** The native side saw a click outside the expanded island. */
  onCollapse(handler: () => void): Promise<Unlisten>;
}

export const EVENTS = {
  battery: "ghn://battery",
  a11y: "ghn://a11y",
  collapse: "ghn://collapse",
} as const;

export const tauriIpc: Ipc = {
  getBattery: () => invoke<BatterySnapshot>("battery_get"),
  onBattery: (handler) => listen<BatterySnapshot>(EVENTS.battery, (event) => handler(event.payload)),
  getA11y: () => invoke<A11yFlags>("a11y_get"),
  onA11y: (handler) => listen<A11yFlags>(EVENTS.a11y, (event) => handler(event.payload)),
  getWorkArea: () => invoke<Size>("work_area_get"),
  setIslandRect: (rect, expanded, pinned) => invoke("window_set_island_rect", { rect, expanded, pinned }),
  setFocusable: (focusable) => invoke("window_set_focusable", { focusable }),
  onCollapse: (handler) => listen(EVENTS.collapse, () => handler()),
};

export { isTauri };
