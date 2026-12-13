// The frontend against the mock IPC, over every display density, OS theme and desktop stand-in.
// States: collapsed and expanded exist in the UI today. Music peek and AI answer have components
// (NowPlayingPeek) but no `?hold=` entry in main.tsx or ipc.mock.ts, so they are not shot yet:
// add the state to the mock scenario and to STATES below.
import { expect, test, type Page } from "@playwright/test";
import { mkdirSync } from "node:fs";
import { backdrops, type Backdrop } from "./backdrops";

const STATES = ["collapsed", "expanded"] as const;
const SCALES = [1, 1.25, 1.5, 2] as const;
const SCHEMES = ["light", "dark"] as const;
const OUT = "e2e/out";
const VIEW = { width: 800, height: 420 };
const NOW = "2026-09-30T19:26";

mkdirSync(OUT, { recursive: true });

const url = (state: string, reduce: boolean): string =>
  `/?hold=${state}&now=${NOW}&hour=24&locale=en-GB&battery=72${reduce ? "&reduce=1" : ""}`;

async function open(page: Page, state: string, backdrop: Backdrop, scheme: "light" | "dark", reduce: boolean): Promise<void> {
  await page.emulateMedia({ colorScheme: scheme, reducedMotion: reduce ? "reduce" : "no-preference" });
  await page.setViewportSize(VIEW);
  await page.goto(url(state, reduce));
  await page.waitForSelector("[data-island]");
  // The window starts below a top bar, as the work area does; the backdrop paints behind it.
  await page.evaluate(
    ({ html, topBar }) => {
      const wall = document.createElement("div");
      wall.style.cssText = "position:fixed;inset:0;z-index:-1";
      wall.innerHTML = html;
      document.body.prepend(wall);
      const root = document.getElementById("root")!;
      root.style.cssText = `position:fixed;inset:0;transform:translateY(${topBar}px)`;
    },
    { html: backdrop.html(scheme), topBar: backdrop.topBar },
  );
  await page.evaluate(() => document.fonts.ready);
  // The expanded height is measured after mount and the island springs to it: wait for the path to rest.
  await page.waitForFunction(
    () =>
      new Promise<boolean>((resolve) => {
        const path = document.querySelector("svg path");
        const first = path?.getAttribute("d");
        setTimeout(() => resolve(!!first && first === path?.getAttribute("d")), 450);
      }),
    undefined,
    { timeout: 10_000, polling: 500 },
  );
}

interface Facts {
  island: { left: number; right: number; top: number; bottom: number; width: number; height: number };
  insets: { name: string; left: number; right: number }[];
  centres: { name: string; offset: number }[];
  overflow: string[];
  inspected: number;
}

async function facts(page: Page, state: string, band: number): Promise<Facts> {
  return page.evaluate(
    ({ state, band }) => {
      const box = (el: Element) => el.getBoundingClientRect();
      const path = box(document.querySelector("svg path")!);
      const island = { left: path.left, right: path.right, top: path.top, bottom: path.bottom, width: path.width, height: path.height };
      const visible = (el: Element) => !el.closest("[aria-hidden='true'], [inert]");
      const insets: Facts["insets"] = [];
      const centres: Facts["centres"] = [];
      const overflow: string[] = [];
      let inspected = 0;

      // 1. No text node past its container or past the island; no element scrolls sideways.
      const walker = document.createTreeWalker(document.getElementById("root")!, NodeFilter.SHOW_TEXT);
      for (let node = walker.nextNode(); node; node = walker.nextNode()) {
        const parent = node.parentElement;
        if (!parent || !node.textContent?.trim() || !visible(parent)) continue;
        const range = document.createRange();
        range.selectNodeContents(node);
        const r = range.getBoundingClientRect();
        inspected++;
        if (r.left < island.left - 1 || r.right > island.right + 1 || r.bottom > island.bottom + 1) {
          overflow.push(`"${node.textContent.trim()}" leaves the island`);
        }
        for (let el: Element | null = parent; el && el !== document.body; el = el.parentElement) {
          if (el.scrollWidth > el.clientWidth + 1 && getComputedStyle(el).display !== "inline") {
            overflow.push(`${el.tagName.toLowerCase()}[${el.getAttribute("data-part") ?? ""}] scrollWidth ${el.scrollWidth} > ${el.clientWidth}`);
          }
        }
      }

      // 2. Inset symmetry and 3. vertical centring of the pill content.
      const pair = (name: string, a: Element | null, b: Element | null) => {
        if (!a || !b) return;
        inspected++;
        insets.push({ name, left: box(a).left - island.left, right: island.right - box(b).right });
      };
      if (state === "collapsed") {
        const strip = document.querySelector("[data-part=collapsed]")!;
        const time = strip.querySelector("[data-part=time]");
        const battery = strip.querySelector("[data-part=battery]");
        pair("pill time to battery", time, battery);
        for (const [name, el] of [["time", time], ["battery", battery]] as const) {
          if (!el) continue;
          inspected++;
          const b = box(el);
          centres.push({ name, offset: (b.top + b.bottom) / 2 - (island.top + band / 2) });
        }
      } else {
        const exp = document.querySelector("[data-part=expanded]")!;
        pair("status row", exp.querySelector("[data-part=clock]"), exp.querySelector("[data-part=battery]"));
        const field = exp.querySelector("[data-slot=command-bar] > *");
        pair("command field", field, field);
        const sep = exp.querySelectorAll("[role=separator]");
        pair("divider", sep[0] ?? null, sep[0] ?? null);
      }
      return { island, insets, centres, overflow, inspected };
    },
    { state, band },
  );
}

for (const scale of SCALES) {
  test.describe(`scale ${scale}`, () => {
    test.use({ deviceScaleFactor: scale });
    for (const scheme of SCHEMES) {
      for (const backdrop of backdrops) {
        for (const state of STATES) {
          test(`${state} ${backdrop.name} ${scheme} ${scale}x`, async ({ page }) => {
            await open(page, state, backdrop, scheme, false);
            const f = await facts(page, state, 32);
            expect(f.inspected, "the page check inspected nothing").toBeGreaterThan(0);
            expect(f.overflow, "text overflow").toEqual([]);
            for (const i of f.insets) {
              expect(Math.abs(i.left - i.right), `${i.name} inset ${i.left.toFixed(2)} vs ${i.right.toFixed(2)}`).toBeLessThanOrEqual(1);
            }
            for (const c of f.centres) {
              expect(Math.abs(c.offset), `${c.name} centre offset in the pill`).toBeLessThanOrEqual(1);
            }
            expect(f.island.top, "island flush with the work-area top").toBeCloseTo(backdrop.topBar, 0);
            expect(Math.abs(f.island.left + f.island.width / 2 - VIEW.width / 2), "island centred").toBeLessThanOrEqual(1 / scale);
            await page.screenshot({ path: `${OUT}/${state}-${backdrop.name}-${scheme}-${scale}x.png`, clip: { x: 0, y: 0, width: VIEW.width, height: VIEW.height } });
          });
        }
      }
    }
  });
}

// Reduce motion changes transitions, not where things rest: the island must settle to the same
// rectangle. Pixel equality is too strict: the spring's last sub-pixel tail leaves 1-level
// anti-aliasing differences on the edge (856 pixels differed by one level in the expanded frame).
test.describe("reduce motion", () => {
  for (const state of STATES) {
    test(`${state} settles to the same rectangle`, async ({ browser }) => {
      const settle = async (reduce: boolean) => {
        const ctx = await browser.newContext({ deviceScaleFactor: 1 });
        const page = await ctx.newPage();
        await open(page, state, backdrops[0]!, "light", reduce);
        await page.screenshot({ path: reduce ? `${OUT}/${state}-win11-light-1x-reduce.png` : undefined, clip: { x: 0, y: 0, width: VIEW.width, height: VIEW.height } });
        const box = await page.evaluate(() => {
          const r = document.querySelector("svg path")!.getBoundingClientRect();
          return [r.left, r.top, r.width, r.height];
        });
        await ctx.close();
        return box;
      };
      const [moving, still] = [await settle(false), await settle(true)];
      moving.forEach((v, i) => expect(Math.abs(v - still[i]!), `box[${i}] ${v} vs ${still[i]}`).toBeLessThanOrEqual(0.5));
    });
  }
});

// The Settings window (settings.html) against the mock: both OS themes, a no-credential-store
// machine, and the same checks as the panel (nothing wider than the window, every control named).
test.describe("settings window", () => {
  const SETTINGS_VIEW = { width: 560, height: 640 };
  for (const scheme of SCHEMES) {
    for (const [name, query] of [["default", ""], ["no-secret-service", "?keystore=none&key=set"]] as const) {
      test(`${name} ${scheme}`, async ({ page }) => {
        await page.emulateMedia({ colorScheme: scheme });
        await page.setViewportSize(SETTINGS_VIEW);
        await page.goto(`/settings.html${query}`);
        await page.waitForSelector("main h2");
        await page.evaluate(() => document.fonts.ready);
        const facts = await page.evaluate(() => {
          const controls = [...document.querySelectorAll<HTMLElement>("input, button")];
          const unnamed = controls.filter((el) => !((el as HTMLInputElement).labels?.length || el.getAttribute("aria-label") || el.textContent?.trim()));
          const wide = [...document.querySelectorAll<HTMLElement>("main *")].filter((el) => el.getBoundingClientRect().right > document.documentElement.clientWidth + 1);
          return { count: controls.length, unnamed: unnamed.length, wide: wide.map((el) => el.tagName), scrollsSideways: document.documentElement.scrollWidth > document.documentElement.clientWidth };
        });
        expect(facts.count, "the check inspected no controls").toBeGreaterThan(8);
        expect(facts.unnamed, "controls without a label").toBe(0);
        expect(facts.wide, "elements past the window's right edge").toEqual([]);
        expect(facts.scrollsSideways).toBe(false);
        if (query) await expect(page.getByText("not remembered after restart")).toBeVisible();
        await page.screenshot({ path: `${OUT}/settings-${name}-${scheme}.png`, fullPage: true });
      });
    }
  }
});
