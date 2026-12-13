import type { BatterySnapshot } from "./types";

const MINUTES_PER_HOUR = 60;

export function formatPercent(percent: number, locale: string): string {
  return new Intl.NumberFormat(locale, { style: "percent", maximumFractionDigits: 0 }).format(percent / 100);
}

/** Same words as the Mac and ghn-core: "1:25 left" or "0:40 to full". Null when unknown. */
export function timeDescription(battery: BatterySnapshot): string | null {
  const minutes = battery.minutesRemaining;
  if (!battery.hasBattery || minutes === null || minutes === 0) return null;
  const clock = `${Math.floor(minutes / MINUTES_PER_HOUR)}:${String(minutes % MINUTES_PER_HOUR).padStart(2, "0")}`;
  return battery.isCharging ? `${clock} to full` : `${clock} left`;
}

/** Spoken form for the accessible name. */
export function batteryLabel(battery: BatterySnapshot, locale: string): string {
  const parts = [`Battery ${formatPercent(battery.percent, locale)}`];
  if (battery.isCharging) parts.push("charging");
  else if (battery.isPluggedIn) parts.push("plugged in");
  const remaining = timeDescription(battery);
  if (remaining) parts.push(remaining);
  return parts.join(", ");
}
