// The browser stand-in for the shell, so `pnpm dev` runs without Tauri. Scenarios come from the
// query string: ?battery=none|72|8|charging  &locale=de-DE  &hour=12|24  &now=2026-09-30T19:26
// &reduce=1  &contrast=1  &hold=expanded
import type { A11yFlags } from "./a11y";
import type { BatterySnapshot } from "./battery/types";
import type { Ipc, Rect } from "./ipc";

export interface MockScenario {
  battery: BatterySnapshot;
  a11y: A11yFlags;
  locale: string;
  hourCycle: "h12" | "h23" | undefined;
  now: (() => Date) | undefined;
  hold: "collapsed" | "expanded";
}

const FIXED_BATTERY: Record<string, BatterySnapshot> = {
  charging: { percent: 72, isCharging: true, isPluggedIn: true, minutesRemaining: 40, hasBattery: true },
  low: { percent: 8, isCharging: false, isPluggedIn: false, minutesRemaining: 15, hasBattery: true },
  none: { percent: 100, isCharging: false, isPluggedIn: true, minutesRemaining: null, hasBattery: false },
};
const DEFAULT_BATTERY: BatterySnapshot = { percent: 72, isCharging: false, isPluggedIn: false, minutesRemaining: 130, hasBattery: true };

export function scenarioFromQuery(search: string, navigatorLocale: string): MockScenario {
  const q = new URLSearchParams(search);
  const batteryParam = q.get("battery") ?? "";
  const numeric = Number(batteryParam);
  const battery = FIXED_BATTERY[batteryParam] ?? (batteryParam !== "" && Number.isFinite(numeric)
    ? { ...DEFAULT_BATTERY, percent: numeric }
    : DEFAULT_BATTERY);
  const fixed = q.get("now");
  const hour = q.get("hour");
  return {
    battery,
    a11y: { reduceMotion: q.get("reduce") === "1", highContrast: q.get("contrast") === "1" },
    locale: q.get("locale") ?? navigatorLocale,
    hourCycle: hour === "24" ? "h23" : hour === "12" ? "h12" : undefined,
    now: fixed ? () => new Date(fixed) : undefined,
    hold: q.get("hold") === "expanded" ? "expanded" : "collapsed",
  };
}

export interface MockIpc extends Ipc {
  /** Every rect the island reported, for tests and the dev overlay. */
  readonly rects: Rect[];
  readonly focusable: boolean[];
  collapse(): void;
}

export function createMockIpc(scenario: Pick<MockScenario, "battery" | "a11y">, work = { width: 1440, height: 900 }): MockIpc {
  const collapseHandlers = new Set<() => void>();
  const rects: Rect[] = [];
  const focusable: boolean[] = [];
  return {
    rects,
    focusable,
    getBattery: async () => scenario.battery,
    onBattery: async () => () => undefined,
    getA11y: async () => scenario.a11y,
    onA11y: async () => () => undefined,
    getWorkArea: async () => work,
    setIslandRect: async (rect) => void rects.push(rect),
    setFocusable: async (value) => void focusable.push(value),
    onCollapse: async (handler) => {
      collapseHandlers.add(handler);
      return () => collapseHandlers.delete(handler);
    },
    collapse: () => collapseHandlers.forEach((handler) => handler()),
  };
}
