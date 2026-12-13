// Locale-aware time and date text through Intl, so 12 h and 24 h, day period position and digit
// shapes follow the user's region. Nothing here is hand-formatted.
export type HourCycle = "h11" | "h12" | "h23" | "h24";

/** One run of formatted time; `period` marks the am/pm run so the UI can draw it smaller. */
export interface TimeRun {
  text: string;
  period: boolean;
}

const timeFormat = (locale: string, hourCycle?: HourCycle): Intl.DateTimeFormat =>
  new Intl.DateTimeFormat(locale, {
    hour: "numeric",
    minute: "2-digit",
    ...(hourCycle ? { hourCycle } : {}),
  });

export function formatTime(date: Date, locale: string, hourCycle?: HourCycle): string {
  return timeFormat(locale, hourCycle).format(date);
}

/** Runs in display order; literals between the number and the period stay with the number. */
export function timeRuns(date: Date, locale: string, hourCycle?: HourCycle): TimeRun[] {
  const runs: TimeRun[] = [];
  for (const part of timeFormat(locale, hourCycle).formatToParts(date)) {
    const period = part.type === "dayPeriod";
    const last = runs[runs.length - 1];
    if (last && last.period === period) last.text += part.value;
    else runs.push({ text: part.value, period });
  }
  return runs;
}

export function formatDate(date: Date, locale: string): string {
  return new Intl.DateTimeFormat(locale, { weekday: "long", day: "numeric", month: "long" }).format(date);
}

/** ISO local date-time for the <time> element, so assistive tech gets a machine value. */
export function isoMinute(date: Date): string {
  const pad = (value: number): string => String(value).padStart(2, "0");
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
}
