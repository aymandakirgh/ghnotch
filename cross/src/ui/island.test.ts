// State-driven rendering through the server renderer: no DOM needed, and the same markup the
// client hydrates from.
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";
import { createMockIpc } from "../ipc.mock";
import { NO_BATTERY, type BatterySnapshot } from "../battery/types";
import { COLLAPSED, EXPANDED } from "../state";
import { Island, type IslandProps } from "./Island";

const NOW = new Date("2026-09-30T19:26:00");
const battery: BatterySnapshot = { percent: 72, isCharging: false, isPluggedIn: false, minutesRemaining: 130, hasBattery: true };
const a11y = { reduceMotion: false, highContrast: false };

const render = (props: Partial<IslandProps> = {}): string =>
  renderToStaticMarkup(
    createElement(Island, {
      ipc: createMockIpc({ battery, a11y }),
      locale: "en-US",
      now: () => NOW,
      workArea: { width: 1440, height: 900 },
      initialBattery: battery,
      initialA11y: a11y,
      ...props,
    }),
  );

describe("collapsed pill", () => {
  const html = render();
  it("shows the time and the battery", () => {
    expect(html).toContain('data-island="collapsed"');
    expect(html).toMatch(/<time[^>]*data-part="time"[^>]*>7:26\sPM<\/time>/);
    expect(html).toContain("72%");
  });
  it("uses tabular digits so 12 h and 24 h never jitter the width", () => {
    expect(html).toContain("font-variant-numeric:tabular-nums");
  });
  it("hides the battery when the machine has none", () => {
    const none = render({ initialBattery: NO_BATTERY });
    // The stylesheet names the part too, so look for the element itself.
    expect(none).not.toContain('data-part="battery" style');
    expect(none).toContain('data-part="time"');
  });
  it("follows the locale's hour cycle", () => {
    expect(render({ locale: "de-DE" })).toMatch(/>19:26<\/time>/);
    expect(render({ locale: "en-US", hourCycle: "h23" })).toMatch(/>19:26<\/time>/);
  });
  it("is a button that says it is closed", () => {
    expect(html).toContain('aria-expanded="false"');
    expect(html).toContain('aria-label="Open island"');
  });
});

describe("expanded panel", () => {
  const html = render({ initialState: EXPANDED });
  it("renders the panel as active and the band steps aside", () => {
    expect(html).toContain('data-island="expanded"');
    expect(html).toContain('aria-expanded="true"');
    expect(html).toContain('data-part="expanded" lang="en-US" tabindex="-1" aria-hidden="false"');
    expect(html).toContain("2:10 left");
  });
  it("keeps the panel inert while collapsed", () => {
    const closed = render({ initialState: COLLAPSED });
    expect(closed).toContain('aria-hidden="true"');
    expect(closed).toContain("inert");
  });
  it("splits the day period into its own run", () => {
    expect(html).toMatch(/data-part="day-period"[^>]*>PM</);
  });
  it("leaves the command bar slot and drops the Now Playing section when nothing plays", () => {
    expect(html).toContain('data-slot="command-bar"');
    expect(html).not.toContain("Nothing playing");
    expect(html).not.toContain('data-slot="now-playing"');
  });
});

describe("accessibility paths", () => {
  it("draws system colours under high contrast", () => {
    const html = render({ initialState: EXPANDED, initialA11y: { reduceMotion: false, highContrast: true } });
    expect(html).toContain('fill="Canvas"');
    expect(html).toContain('stroke="ButtonText"');
    expect(html).toContain("CanvasText");
    expect(html).not.toContain("url(#island-stroke)");
  });
  it("draws black with the gradient stroke otherwise", () => {
    const html = render();
    expect(html).toContain('fill="black"');
    expect(html).toContain("url(#island-stroke)");
  });
  it("turns off the band fade under reduce motion", () => {
    const html = render({ initialA11y: { reduceMotion: true, highContrast: false } });
    expect(html).toContain("transition:none");
  });
});
