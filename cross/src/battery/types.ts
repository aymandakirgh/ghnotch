// Mirrors ghn-core's BatterySnapshot (camelCase over the IPC).
export interface BatterySnapshot {
  percent: number;
  isCharging: boolean;
  isPluggedIn: boolean;
  minutesRemaining: number | null;
  /** False on desktops: the battery is hidden in every state. */
  hasBattery: boolean;
}

export const NO_BATTERY: BatterySnapshot = {
  percent: 100,
  isCharging: false,
  isPluggedIn: true,
  minutesRemaining: null,
  hasBattery: false,
};

/** Mac BatteryView: at or below this, off AC, the battery turns red. */
export const LOW_BATTERY_PERCENT = 10;

export const isLow = (battery: BatterySnapshot): boolean =>
  battery.hasBattery && !battery.isCharging && !battery.isPluggedIn && battery.percent <= LOW_BATTERY_PERCENT;
