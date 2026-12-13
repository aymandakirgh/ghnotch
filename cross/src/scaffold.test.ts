import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const conf = JSON.parse(
  readFileSync(new URL("../src-tauri/tauri.conf.json", import.meta.url), "utf8"),
);

describe("tauri.conf.json (architecture section 1)", () => {
  const win = conf.app.windows[0];
  it("uses the agreed identifier and bundle targets", () => {
    expect(conf.identifier).toBe("company.gh.notch");
    expect(conf.bundle.targets).toEqual(["nsis", "msi", "appimage", "deb"]);
  });
  it("declares a transparent undecorated topmost taskbar-less non-focusable window", () => {
    expect(win).toMatchObject({
      transparent: true,
      decorations: false,
      alwaysOnTop: true,
      skipTaskbar: true,
      focusable: false,
      shadow: false,
    });
  });
});
