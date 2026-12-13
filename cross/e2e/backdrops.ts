// Stand-ins for the desktop the island sits on. Not the real shells: a top strip (or none) and the
// work-area offset each one causes, so the island is judged next to something a user would see.
export interface Backdrop {
  name: "win11" | "win10" | "gnome" | "kde";
  /** Height of a bar at the top of the screen; the island window starts below it. */
  topBar: number;
  html: (scheme: "light" | "dark") => string;
}

const wallpaper = (scheme: "light" | "dark", hue: number): string =>
  scheme === "light"
    ? `linear-gradient(160deg, hsl(${hue} 70% 78%), hsl(${hue + 40} 60% 62%))`
    : `linear-gradient(160deg, hsl(${hue} 45% 26%), hsl(${hue + 40} 50% 14%))`;

const bar = (height: number, css: string, inner = ""): string =>
  `<div style="position:absolute;left:0;right:0;top:0;height:${height}px;${css}">${inner}</div>`;

export const backdrops: Backdrop[] = [
  {
    name: "win11",
    topBar: 0,
    // Windows 11: taskbar at the bottom, so the top of the screen is bare wallpaper.
    html: (s) => `<div style="position:absolute;inset:0;background:${wallpaper(s, 210)}"></div>
      <div style="position:absolute;left:0;right:0;bottom:0;height:48px;background:${s === "light" ? "#f3f3f3cc" : "#202020cc"}"></div>`,
  },
  {
    name: "win10",
    topBar: 40,
    // Windows 10 with the taskbar moved to the top (the case the work area has to handle).
    html: (s) => `<div style="position:absolute;inset:0;background:${wallpaper(s, 200)}"></div>
      ${bar(40, `background:${s === "light" ? "#e6e6e6" : "#101010"};border-bottom:1px solid #8884`)}`,
  },
  {
    name: "gnome",
    topBar: 32,
    html: (s) => `<div style="position:absolute;inset:0;background:${wallpaper(s, 20)}"></div>
      ${bar(32, "background:#000;color:#fff;font:600 13px sans-serif;display:flex;align-items:center;justify-content:space-between;padding:0 12px;box-sizing:border-box", "<span>Activities</span><span>Wed 13 Dec</span><span>&#9679;</span>")}`,
  },
  {
    name: "kde",
    topBar: 0,
    // Plasma: floating panel at the bottom, wallpaper to the top edge.
    html: (s) => `<div style="position:absolute;inset:0;background:${wallpaper(s, 270)}"></div>
      <div style="position:absolute;left:8px;right:8px;bottom:8px;height:44px;border-radius:8px;background:${s === "light" ? "#eff0f1d9" : "#232629d9"}"></div>`,
  },
];
