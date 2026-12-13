// Long and localized text must fit the layout widths. Node has no font metrics, so widths are a
// pessimistic estimate (0.62 em per Latin glyph, 1 em per CJK glyph); the browser check in
// e2e/out-b4 measures real scrollWidth against clientWidth for the same strings.
import { describe, expect, it } from "vitest";
import { formatPercent } from "../battery/format";
import { formatDate, formatTime } from "../clock/format";
import { NotchLayout } from "../layout";
import { spacing, symbolSize, typeScale, type TypeRoleName } from "./spacing.provisional";

const LATIN_EM = 0.62;
const CJK_EM = 1;
const CJK = /[　-鿿＀-￯]/;
const estimate = (text: string, role: TypeRoleName): number =>
  [...text].reduce((sum, ch) => sum + typeScale[role].size * (CJK.test(ch) ? CJK_EM : LATIN_EM), 0);

const layout = new NotchLayout({ workArea: { x: 0, y: 0, width: 1440, height: 900 } });
const LOCALES = ["en-US", "en-GB", "de-DE", "ja-JP", "it-IT", "fr-FR", "ar-EG", "ru-RU"];
const DAYS = Array.from({ length: 366 }, (_, i) => new Date(2028, 0, 1 + i)); // leap year: every weekday x month pairing

describe("date line in the expanded column", () => {
  const available = layout.islandSize({ kind: "expanded" }).width - 2 * spacing.panelSide;
  it.each(LOCALES)("%s fits on one line", (locale) => {
    const widest = Math.max(...DAYS.map((day) => estimate(formatDate(day, locale), "caption")));
    expect(widest).toBeLessThanOrEqual(available);
  });
  it("is checked against real strings", () => {
    expect(formatDate(new Date("2026-09-30T12:00:00"), "de-DE")).toBe("Mittwoch, 30. September");
    expect(formatDate(new Date("2026-09-30T12:00:00"), "ja-JP")).toContain("水曜日");
  });
});

describe("collapsed pill", () => {
  const slot = layout.notchWidth() - 2 * spacing.flankGap;
  const batteryWidth = (locale: string): number =>
    symbolSize.regular * 2 + spacing.inline + estimate(formatPercent(100, locale), "menuBar");
  it.each(LOCALES)("%s time and battery share the pill without touching", (locale) => {
    const times = [false, true].flatMap((h24) =>
      Array.from({ length: 24 }, (_, hour) => formatTime(new Date(2026, 8, 30, hour, 59), locale, h24 ? "h23" : "h12")),
    );
    const widest = Math.max(...times.map((text) => estimate(text, "menuBar")));
    expect(widest + spacing.group + batteryWidth(locale)).toBeLessThanOrEqual(slot);
  });
});
