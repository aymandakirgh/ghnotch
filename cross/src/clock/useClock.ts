import { useEffect, useState } from "react";
import { MS_PER_MINUTE } from "./constants";

/** Re-renders on the minute. `now` is injectable so the mock and tests own the time. */
export function useClock(now: () => Date): Date {
  const [date, setDate] = useState<Date>(() => now());
  useEffect(() => {
    let handle: ReturnType<typeof setTimeout>;
    const arm = (): void => {
      const current = now();
      setDate(current);
      handle = setTimeout(arm, MS_PER_MINUTE - (current.getTime() % MS_PER_MINUTE));
    };
    arm();
    return () => clearTimeout(handle);
  }, [now]);
  return date;
}
