// Port of ArtworkColor.swift: one accent colour from the cover, lifted until it reads on black.
// The pure math is testable on its own; `accentFromUrl` adds the canvas average (an OffscreenCanvas
// instead of CIAreaAverage) and caches per art key, so a song is sampled once.
import {
  ACCENT_CACHE_MAX,
  ACCENT_MIN_CONTRAST,
  ACCENT_SAMPLE,
  ACCENT_STEP,
  BYTE_MAX,
  CONTRAST_FLARE,
  ALPHA_OFFSET,
  HUE_BLUE_OFFSET,
  HUE_SECTORS,
  LUMA_BLUE,
  LUMA_GREEN,
  LUMA_RED,
  RGBA_STRIDE,
  WCAG_GAMMA,
  WCAG_LINEAR_CUTOFF,
  WCAG_LINEAR_DIVISOR,
  WCAG_OFFSET,
  WCAG_SCALE,
} from "./constants";

export interface RGB {
  red: number;
  green: number;
  blue: number;
}

const clamp01 = (v: number): number => (Number.isFinite(v) ? Math.min(1, Math.max(0, v)) : 0);

export const makeRGB = (red: number, green: number, blue: number): RGB => ({
  red: clamp01(red),
  green: clamp01(green),
  blue: clamp01(blue),
});

export const WHITE: RGB = makeRGB(1, 1, 1);

const linear = (c: number): number =>
  c <= WCAG_LINEAR_CUTOFF ? c / WCAG_LINEAR_DIVISOR : ((c + WCAG_OFFSET) / WCAG_SCALE) ** WCAG_GAMMA;

export const luminance = (c: RGB): number =>
  LUMA_RED * linear(c.red) + LUMA_GREEN * linear(c.green) + LUMA_BLUE * linear(c.blue);

/** WCAG contrast ratio against pure black. */
export const contrastOnBlack = (c: RGB): number => (luminance(c) + CONTRAST_FLARE) / CONTRAST_FLARE;

export interface HSB {
  hue: number;
  saturation: number;
  brightness: number;
}

export function hsbOf(c: RGB): HSB {
  const max = Math.max(c.red, c.green, c.blue);
  const min = Math.min(c.red, c.green, c.blue);
  const delta = max - min;
  const saturation = max === 0 ? 0 : delta / max;
  let hue = 0;
  if (delta > 0) {
    if (max === c.red) hue = ((c.green - c.blue) / delta) % HUE_SECTORS;
    else if (max === c.green) hue = (c.blue - c.red) / delta + 2;
    else hue = (c.red - c.green) / delta + HUE_BLUE_OFFSET;
    hue /= HUE_SECTORS;
    if (hue < 0) hue += 1;
  }
  return { hue, saturation, brightness: max };
}

export function rgbOf(hue: number, saturation: number, brightness: number): RGB {
  const scaled = (hue - Math.floor(hue)) * HUE_SECTORS;
  const sector = Math.floor(scaled) % HUE_SECTORS;
  const fraction = scaled - Math.floor(scaled);
  const low = brightness * (1 - saturation);
  const falling = brightness * (1 - saturation * fraction);
  const rising = brightness * (1 - saturation * (1 - fraction));
  const sectors: RGB[] = [
    makeRGB(brightness, rising, low),
    makeRGB(falling, brightness, low),
    makeRGB(low, brightness, rising),
    makeRGB(low, falling, brightness),
    makeRGB(rising, low, brightness),
    makeRGB(brightness, low, falling),
  ];
  return sectors[sector] ?? sectors[0] ?? WHITE;
}

/** Raise brightness until the colour reaches `minimum` on black; then blend toward white. */
export function lifted(color: RGB, minimum = ACCENT_MIN_CONTRAST): RGB {
  if (contrastOnBlack(color) >= minimum) return color;
  const hsb = hsbOf(color);
  let value = hsb.brightness;
  while (value < 1) {
    value = Math.min(1, value + ACCENT_STEP);
    const candidate = rgbOf(hsb.hue, hsb.saturation, value);
    if (contrastOnBlack(candidate) >= minimum) return candidate;
  }
  const bright = rgbOf(hsb.hue, hsb.saturation, 1);
  let mix = 0;
  while (mix < 1) {
    mix = Math.min(1, mix + ACCENT_STEP);
    const candidate = makeRGB(
      bright.red + (1 - bright.red) * mix,
      bright.green + (1 - bright.green) * mix,
      bright.blue + (1 - bright.blue) * mix,
    );
    if (contrastOnBlack(candidate) >= minimum) return candidate;
  }
  return WHITE;
}

/** Alpha-weighted mean of RGBA bytes; null when every pixel is transparent. */
export function averageOfPixels(rgba: ArrayLike<number>): RGB | null {
  let r = 0;
  let g = 0;
  let b = 0;
  let weight = 0;
  const stride = RGBA_STRIDE;
  for (let i = 0; i + stride <= rgba.length; i += stride) {
    const a = (rgba[i + ALPHA_OFFSET] ?? 0) / BYTE_MAX;
    r += ((rgba[i] ?? 0) / BYTE_MAX) * a;
    g += ((rgba[i + 1] ?? 0) / BYTE_MAX) * a;
    b += ((rgba[i + 2] ?? 0) / BYTE_MAX) * a;
    weight += a;
  }
  return weight > 0 ? makeRGB(r / weight, g / weight, b / weight) : null;
}

export const accentFromPixels = (rgba: ArrayLike<number>): RGB | null => {
  const average = averageOfPixels(rgba);
  return average ? lifted(average) : null;
};

export const cssColor = (c: RGB): string =>
  `rgb(${Math.round(c.red * BYTE_MAX)} ${Math.round(c.green * BYTE_MAX)} ${Math.round(c.blue * BYTE_MAX)})`;

const cache = new Map<string, RGB | null>();

/**
 * Accent of the image at `url`, cached under `key` (the art key: position and play state never
 * bust it). Null on any failure: a CORS-blocked or undecodable image keeps the default accent.
 */
export async function accentFromUrl(key: string, url: string, signal?: AbortSignal): Promise<RGB | null> {
  if (cache.has(key)) return cache.get(key) ?? null;
  try {
    const response = await fetch(url, { signal });
    if (!response.ok) return null;
    const bitmap = await createImageBitmap(await response.blob(), {
      resizeWidth: ACCENT_SAMPLE,
      resizeHeight: ACCENT_SAMPLE,
    });
    const canvas = new OffscreenCanvas(ACCENT_SAMPLE, ACCENT_SAMPLE);
    const ctx = canvas.getContext("2d");
    if (!ctx) return null;
    ctx.drawImage(bitmap, 0, 0, ACCENT_SAMPLE, ACCENT_SAMPLE);
    const accent = accentFromPixels(ctx.getImageData(0, 0, ACCENT_SAMPLE, ACCENT_SAMPLE).data);
    if (cache.size >= ACCENT_CACHE_MAX) cache.delete(cache.keys().next().value as string);
    cache.set(key, accent);
    return accent;
  } catch {
    return null;
  }
}
