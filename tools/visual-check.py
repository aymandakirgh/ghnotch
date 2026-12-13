#!/usr/bin/env python3
"""Pixel checks over the snapshots `tools/snapshot.sh` writes (DEBUG `--snapshot`).

Each snapshot `<seq>_<step>_<ms>.png` has two sidecars from the app itself: `.rgba` (the
island's own pixels BEFORE the wallpaper is composited, deflate-compressed, premultiplied)
and `.json` (pixel size, state, notch metrics). Testing the island's pixels rather than the
composite is what makes transparency measurable: over a grey wallpaper a see-through black
box and a grey fill look the same.

Checks (each prints how many snapshots it inspected; zero inspected is a failure):
  D1 opaque    no flat, partly transparent region in ANY snapshot; collapsed island on a notched
               display is exactly the hardware notch rect (settled holds)
  D2 peek      track-change peek: taller than the notch band, centred on the notch within
               1 pt, inside the panel, content padded away from the island edges
  D3 expanded  settled expanded panel with music: art, scrubber, controls and every other
               section are drawn
  D4 contrast  clock digits ~92 % white, section label ~58 % white
  D5 thinking  ai_thinking: two frames ~400 ms apart differ in the border highlight (accent pixels moved)
  D6 streaming ai_streaming: the answer grew between two frames ~400 ms apart
  D7 orb       ai_orb: collapsed island widened, accent orb on the right wing only
  D8 ai peek   ai_peek: the answer's first line sits inside the island, padded, left-aligned tile
  D9 flanks    np_start / np_pause / np_track held: the time digits (left) and the battery (right) are
               drawn beside the music island, clear of it and inside the panel

Usage: python3 -I tools/visual-check.py <snapshot-dir>      exits 1 on any failure
"""
import json
import re
import sys
import zlib
from pathlib import Path

import numpy as np
from numpy.lib.stride_tricks import sliding_window_view

SETTLED_MS = 1400  # a held step is captured at 1500 and 3000 ms; a plain one at ~700 ms
NAME = re.compile(r"^(\d+)_(.+)_(\d+)$")

PRIMARY = 0.92
SECONDARY = 0.58


class Snap:
    def __init__(self, png: Path):
        match = NAME.match(png.stem)
        self.path = png
        self.step = match.group(2) if match else png.stem
        self.ms = int(match.group(3)) if match else 0
        meta = json.loads(png.with_suffix(".json").read_text())
        self.meta = meta
        self.scale = meta["scale"]
        self.w, self.h = meta["width"], meta["height"]
        raw = zlib.decompress(png.with_suffix(".rgba").read_bytes(), -15)
        rows = np.frombuffer(raw, dtype=np.uint8).reshape(self.h, meta["bytesPerRow"])
        self.px = rows[:, : self.w * 4].reshape(self.h, self.w, 4).astype(np.int16)
        self.alpha = self.px[:, :, 3]
        # Premultiplied over black is the colour as seen on an opaque island; the checks that
        # read colour only look at fully opaque pixels, where both forms agree.
        self.rgb = self.px[:, :, :3]
        self.luma = (0.299 * self.rgb[:, :, 0] + 0.587 * self.rgb[:, :, 1] + 0.114 * self.rgb[:, :, 2])
        self.state = meta.get("state", "")

    @property
    def label(self) -> str:
        return self.path.name

    @property
    def settled(self) -> bool:
        return self.ms >= SETTLED_MS

    def pt(self, px: float) -> float:
        return px / self.scale

    def island_bbox(self):
        """Bounding box (x0, x1, y0, y1) of fully opaque pixels, x1 and y1 inclusive.

        Under a music or answer island the time and battery are drawn in the menu-bar band
        beside it, so the island's own width is read from the rows below that band."""
        opaque = self.alpha >= 250
        if self.state in ("peek", "activity"):
            band = int(self.meta["notchHeight"] * self.scale)
            below = opaque[band:]
            if below.any():
                ys, xs = np.nonzero(below)
                top = np.nonzero(opaque[:, self.w // 2])[0]
                return (int(xs.min()), int(xs.max()),
                        int(top.min()) if len(top) else band, int(ys.max()) + band)
        ys, xs = np.nonzero(opaque)
        if len(xs) == 0:
            return None
        return int(xs.min()), int(xs.max()), int(ys.min()), int(ys.max())


def window_extent(plane: np.ndarray, size: int):
    """Per-pixel (min, max) of `plane` over a size x size window, valid positions only."""
    rows = sliding_window_view(plane, size, axis=0)
    lo, hi = rows.min(-1), rows.max(-1)
    cols_lo = sliding_window_view(lo, size, axis=1).min(-1)
    cols_hi = sliding_window_view(hi, size, axis=1).max(-1)
    return cols_lo, cols_hi


# --- D1 ----------------------------------------------------------------------------------

def check_opaque(snap: Snap):
    """A fill is opaque or absent. A flat region of partial alpha is a fading fill."""
    lo, hi = window_extent(snap.alpha, 7)
    flat_partial = (lo >= 24) & (hi <= 244) & ((hi - lo) <= 2)
    count = int(flat_partial.sum())
    if count > 200:
        return [f"{count} px of flat partly transparent fill (alpha 24..244)"]
    # An opaque fill must be near-black, not a grey slab (wells and chips are <= ~20/255).
    lo_a, _ = window_extent(snap.alpha, 9)
    lum_lo, lum_hi = window_extent(snap.luma.astype(np.int16), 9)
    _, tint_hi = window_extent(np.abs(snap.rgb[:, :, 0] - snap.rgb[:, :, 2]), 9)
    grey = (lo_a >= 255) & (lum_lo >= 48) & (lum_hi <= 215) & ((lum_hi - lum_lo) <= 2) & (tint_hi <= 8)
    count = int(grey.sum())
    if count > 5000:
        return [f"{count} px of flat opaque grey fill (luma 48..215)"]
    return []


def check_collapsed_notch(snap: Snap):
    """Collapsed on a notched display: the island IS the hardware notch rect."""
    meta = snap.meta
    box = black_run(snap)
    if box is None:
        return ["no opaque black region at the top centre"]
    x0, x1, height = box
    want_w = meta["notchWidth"] * snap.scale
    want_h = meta["notchHeight"] * snap.scale
    problems = []
    if abs((x1 - x0 + 1) - want_w) > snap.scale:
        problems.append(f"width {snap.pt(x1 - x0 + 1):.1f} pt, notch is {meta['notchWidth']:.1f} pt")
    if abs(height - want_h) > snap.scale:
        problems.append(f"height {snap.pt(height):.1f} pt, notch is {meta['notchHeight']:.1f} pt")
    centre = (x0 + x1 + 1) / 2
    if abs(centre - snap.w / 2) > snap.scale:
        problems.append(f"centre {snap.pt(centre):.1f} pt, panel centre {snap.pt(snap.w / 2):.1f} pt")
    return problems


def black_run(snap: Snap):
    """Width run (x0, x1) of opaque near-black pixels through the top centre, and its height."""
    mid = snap.w // 2
    row = 1
    ok = (snap.alpha[row] >= 250) & (snap.luma[row] <= 16)
    if not ok[mid]:
        return None
    x0 = mid
    while x0 > 0 and ok[x0 - 1]:
        x0 -= 1
    x1 = mid
    while x1 < snap.w - 1 and ok[x1 + 1]:
        x1 += 1
    column = (snap.alpha[:, mid] >= 250) & (snap.luma[:, mid] <= 16)
    height = 0
    while height < snap.h and column[height]:
        height += 1
    return x0, x1, height


# --- D2 ----------------------------------------------------------------------------------

def content_mask(snap: Snap, below_band: bool = True):
    mask = (snap.alpha >= 250) & (self_max(snap) >= 40)
    if below_band:
        mask[: int(snap.meta["notchHeight"] * snap.scale), :] = False
    return mask


def self_max(snap: Snap):
    return snap.rgb.max(axis=2)


def check_peek(snap: Snap, left_limit: int = 24):
    meta, scale = snap.meta, snap.scale
    box = snap.island_bbox()
    if box is None:
        return ["no island drawn"]
    x0, x1, y0, y1 = box
    width_pt = snap.pt(x1 - x0 + 1)
    height_pt = snap.pt(y1 - y0 + 1)
    problems = []
    centre = (x0 + x1 + 1) / 2
    if abs(centre - snap.w / 2) > scale:
        problems.append(f"island centre is {snap.pt(centre - snap.w / 2):+.1f} pt off the notch")
    if x0 <= 0 or x1 >= snap.w - 1:
        problems.append("island touches the panel edge")
    if height_pt < meta["notchHeight"] + 30:
        problems.append(f"island {height_pt:.0f} pt tall, no content row below the {meta['notchHeight']:.0f} pt band")
    if width_pt < meta["notchWidth"] + 40 or width_pt > 305:
        problems.append(f"island {width_pt:.0f} pt wide (notch {meta['notchWidth']:.0f} pt, cap 300 pt)")
    mask = content_mask(snap)
    ys, xs = np.nonzero(mask)
    if len(xs) < 200:
        return problems + [f"only {len(xs)} content pixels in the row below the notch band"]
    pad = 12 * scale
    left, right = int(xs.min()), int(xs.max())
    if left < x0 + pad:
        problems.append(f"content starts {snap.pt(left - x0):.1f} pt from the island's left edge (< 12 pt)")
    if right > x1 - pad:
        problems.append(f"content reaches {snap.pt(x1 - right):.1f} pt from the island's right edge (< 12 pt)")
    # The row must be left-aligned: the first content pixel is the art tile, near the left padding.
    if left > x0 + left_limit * scale:
        problems.append(f"row is not left-aligned (first content starts more than {left_limit} pt in)")
    return problems


# --- D3 / D4 -----------------------------------------------------------------------------

def row_groups(mask_rows: np.ndarray, gap: int):
    """Contiguous (start, end) row ranges where mask_rows is true, merging gaps under `gap`."""
    groups, start, last = [], None, None
    for y in np.nonzero(mask_rows)[0]:
        if start is None:
            start = last = int(y)
        elif y - last <= gap:
            last = int(y)
        else:
            groups.append((start, last))
            start = last = int(y)
    if start is not None:
        groups.append((start, last))
    return groups


def dividers(snap: Snap, x0: int, x1: int):
    """Rows of the section hairlines: a faint, near-uniform line across most of the island."""
    inner = snap.luma[:, x0 + 24 * snap.scale: x1 - 24 * snap.scale]
    near = (inner >= 14) & (inner <= 28)
    rows = near.mean(axis=1) > 0.9
    return [g for g in row_groups(rows, 1)]


def check_expanded(snap: Snap):
    box = snap.island_bbox()
    if box is None:
        return ["no island drawn"]
    x0, x1, y0, y1 = box
    scale = snap.scale
    band = int(snap.meta["notchHeight"] * scale)
    problems = []
    body = content_mask(snap)
    body[:, :x0] = False
    body[:, x1 + 1:] = False
    # Cover art: a large flat saturated blob (the demo cover is blue).
    r, g, b = (snap.rgb[:, :, i] for i in range(3))
    art = (snap.alpha >= 250) & (b > r + 40) & (b > 90)
    art_count = int(art.sum())
    if art_count < 6000:
        problems.append(f"cover art missing ({art_count} px of cover colour)")
    # Scrubber: a long grey run (track at 16 % white = luma ~41) inside the Now Playing block.
    track = (snap.alpha >= 250) & (snap.luma > 30) & (snap.luma < 55) & (np.abs(r - b) < 6)
    long_rows = np.nonzero(track.sum(axis=1) > 500 * scale / 2)[0]
    if len(long_rows) == 0:
        problems.append("scrubber track missing")
    # Controls: a row group with three separate bright clusters (previous, play/pause, next).
    bright = (snap.alpha >= 250) & (snap.luma >= 200)
    controls = False
    for start, end in row_groups(bright.sum(axis=1) > 0, 6):
        cols = bright[start: end + 1].any(axis=0)
        centre_cols = cols[snap.w // 2 - 70 * scale: snap.w // 2 + 70 * scale]
        runs = int(np.count_nonzero(np.diff(np.concatenate(([0], centre_cols.astype(np.int8)))) == 1))
        if runs >= 3 and (end - start) < 40 * scale:
            controls = True
    if not controls:
        problems.append("transport controls missing (no row with three bright glyphs)")
    # Every other section: the island below the band, in five equal slices, must hold content.
    top, bottom = y0 + band, y1 - 12 * scale
    for index in range(5):
        a = top + (bottom - top) * index // 5
        c = top + (bottom - top) * (index + 1) // 5
        count = int(body[a:c].sum())
        if count < 300:
            problems.append(f"slice {index + 1}/5 of the panel is empty ({count} content px)")
    return problems


def check_contrast(snap: Snap):
    box = snap.island_bbox()
    if box is None:
        return ["no island drawn"]
    x0, x1, y0, y1 = box
    scale = snap.scale
    problems = []
    # Clock digits: the status row is the last section; its left 130 pt hold the large clock.
    region = snap.luma[y1 - 90 * scale: y1 - 22 * scale, x0 + 8 * scale: x0 + 138 * scale]
    clock = float(region.max())
    want = PRIMARY * 255
    if not want - 8 <= clock <= want + 6:
        problems.append(f"clock digits peak at luma {clock:.0f}, want {want:.0f} (92 % white)")
    # Section label: the Today header, just under the hairline that closes the Now Playing block.
    lines = dividers(snap, x0, x1)
    if len(lines) < 2:
        return problems + [f"found {len(lines)} section hairlines, need at least 2 to locate a section label"]
    start = lines[1][1] + 2
    left = snap.luma[start: start + 40 * scale, x0 + 8 * scale: x0 + 120 * scale]
    label = float(left.max())
    want = SECONDARY * 255
    if not want - 14 <= label <= want + 12:
        problems.append(f"section label peaks at luma {label:.0f}, want {want:.0f} (58 % white)")
    return problems


# --- D5..D8: the AI command bar -----------------------------------------------------------

def accent_mask(snap: Snap):
    """Bright cool-accent pixels (the thinking highlight, the orb): blue well above red."""
    r, b = snap.rgb[:, :, 0], snap.rgb[:, :, 2]
    return (snap.alpha >= 250) & (b >= 170) & ((b - r) >= 60)


def frame_pairs(snaps, lo=300, hi=600):
    """Pairs of settled frames of one step whose capture times are lo..hi ms apart."""
    ordered = sorted(snaps, key=lambda s: s.ms)
    return [(a, b) for i, a in enumerate(ordered) for b in ordered[i + 1:] if lo <= b.ms - a.ms <= hi]


def border_mask(snap: Snap):
    """The moving highlight, including its faded shoulders: bluish and clearly above the resting tint."""
    r, b = snap.rgb[:, :, 0], snap.rgb[:, :, 2]
    return (snap.alpha >= 250) & (b >= 110) & ((b - r) >= 35)


def check_thinking(pair):
    first, second = pair
    problems = []
    masks = [border_mask(first), border_mask(second)]
    for snap, mask in zip(pair, masks):
        if int(mask.sum()) < 10:
            problems.append(f"{snap.label}: only {int(mask.sum())} highlight pixels on the border")
    moved = int((masks[0] ^ masks[1]).sum())
    if moved < 20:
        problems.append(f"border highlight did not move between {first.ms} and {second.ms} ms ({moved} px differ)")
    # A frame can catch the highlight entering at an edge, so judge the width on the wider one.
    xs = np.nonzero(max(masks, key=lambda m: int(m.sum())).any(axis=0))[0]
    if len(xs) and snap_pt(first, xs.max() - xs.min()) < 30:
        problems.append("highlight is narrower than 30 pt")
    return problems


def snap_pt(snap: Snap, px):
    return px / snap.scale


def text_pixels(snap: Snap):
    """Count of bright opaque pixels below the notch band (answer text, labels, clock)."""
    mask = (snap.alpha >= 250) & (snap.luma >= 140)
    mask[: int(snap.meta["notchHeight"] * snap.scale), :] = False
    return int(mask.sum())


def check_streaming(pair):
    first, second = pair
    a, b = text_pixels(first), text_pixels(second)
    if b < a + 40:
        return [f"text did not grow between {first.ms} and {second.ms} ms ({a} -> {b} bright px)"]
    return []


def check_orb(snap: Snap):
    box = snap.island_bbox()
    if box is None:
        return ["no island drawn"]
    x0, x1, _, _ = box
    scale, meta = snap.scale, snap.meta
    problems = []
    width_pt = snap.pt(x1 - x0 + 1)
    if width_pt < meta["notchWidth"] + 40:
        problems.append(f"island {width_pt:.0f} pt wide, not widened beyond the {meta['notchWidth']:.0f} pt notch")
    mask = accent_mask(snap)
    band = int(meta["notchHeight"] * scale) + 8 * scale
    mid = snap.w // 2
    half_notch = int(meta["notchWidth"] * scale / 2)
    right = int(mask[:band, mid + half_notch: x1 + 1].sum())
    left = int(mask[:band, x0: mid - half_notch].sum())
    if right < 30:
        problems.append(f"orb missing on the right wing ({right} accent px)")
    if left > 2:
        problems.append(f"{left} accent px on the left wing, the orb belongs on the right")
    return problems


def check_ai_peek(snap: Snap):
    # The answer tile is a faint well with the orb at its centre, so the first bright pixel is the
    # orb: padding (16) plus half the tile (14) plus the orb's glow.
    problems = check_peek(snap, left_limit=48)
    bright = (snap.alpha >= 250) & (snap.luma >= 200)
    bright[: int(snap.meta["notchHeight"] * snap.scale), :] = False
    if int(bright.sum()) < 100:
        problems.append("answer's first line is not drawn (no bright text below the band)")
    return problems


# --- D9: the flanks beside a music island ------------------------------------------------

MIN_FLANK_PX = 40      # bright pixels: "10:41" is far more, a lone battery glyph still clears it
FLANK_GAP_PT = 4       # clear space between a flank's nearest pixel and the island edge
FLANK_EDGE_PT = 2      # and between its farthest pixel and the panel edge


def check_flanks(snap: Snap):
    box = snap.island_bbox()
    if box is None:
        return ["no island drawn"]
    x0, x1, _, _ = box
    scale = snap.scale
    band = int(snap.meta["notchHeight"] * scale)
    bright = (snap.alpha >= 200) & (snap.luma >= 140)
    bright[band:, :] = False
    problems = []
    for side, cols, edge, inside in (
        ("left (time)", slice(0, x0), x0, False),
        ("right (battery)", slice(x1 + 1, snap.w), x1 + 1, True),
    ):
        mask = bright[:, cols]
        count = int(mask.sum())
        if count < MIN_FLANK_PX:
            problems.append(f"{side} flank missing beside the island ({count} bright px)")
            continue
        xs = np.nonzero(mask.any(axis=0))[0] + cols.start
        near = int(xs.min()) - edge if inside else edge - 1 - int(xs.max())
        far = snap.w - 1 - int(xs.max()) if inside else int(xs.min())
        if near < FLANK_GAP_PT * scale:
            problems.append(f"{side} flank is {snap.pt(near):.1f} pt from the island (< {FLANK_GAP_PT} pt)")
        if far < FLANK_EDGE_PT * scale:
            problems.append(f"{side} flank reaches the panel edge ({snap.pt(far):.1f} pt left)")
    return problems


# --- driver ------------------------------------------------------------------------------

def main(argv):
    if len(argv) != 2:
        print(__doc__)
        return 2
    root = Path(argv[1])
    pngs = sorted(root.rglob("*.png"))
    snaps, missing = [], []
    for png in pngs:
        if png.with_suffix(".rgba").exists() and png.with_suffix(".json").exists():
            snaps.append(Snap(png))
        else:
            missing.append(png.name)
    failures = [f"{name}: sidecars missing" for name in missing]

    def run(title, selected, check):
        print(f"{title}: {len(selected)} snapshot(s)")
        if not selected:
            failures.append(f"{title}: no snapshot to inspect")
        for snap in selected:
            for problem in check(snap):
                failures.append(f"{title} {snap.label}: {problem}")

    run("D1 opaque fill (all)", snaps, check_opaque)
    run("D1 collapsed = notch rect",
        [s for s in snaps if s.state == "collapsed" and s.settled and s.meta.get("hasNotch")],
        check_collapsed_notch)
    run("D2 peek layout", [s for s in snaps if s.step == "np_track" and s.state == "peek" and s.settled],
        check_peek)
    expanded = [s for s in snaps if s.step == "np_open" and s.state == "expanded" and s.settled]
    run("D3 expanded with music", expanded, check_expanded)
    run("D4 contrast", expanded, check_contrast)

    def settled_of(step, state):
        return [s for s in snaps if s.step == step and s.state == state and s.settled]

    print(f"D5 thinking border: {len(settled_of('ai_thinking', 'expanded'))} snapshot(s)")
    pairs = frame_pairs(settled_of("ai_thinking", "expanded"))
    if not pairs:
        failures.append("D5 thinking: no two frames 300-600 ms apart")
    for pair in pairs[:1]:
        failures += [f"D5 thinking: {p}" for p in check_thinking(pair)]
    print(f"D6 streaming text: {len(settled_of('ai_streaming', 'expanded'))} snapshot(s)")
    pairs = frame_pairs(settled_of("ai_streaming", "expanded"))
    if not pairs:
        failures.append("D6 streaming: no two frames 300-600 ms apart")
    for pair in pairs[:1]:
        failures += [f"D6 streaming: {p}" for p in check_streaming(pair)]
    run("D7 island orb", settled_of("ai_orb", "activity"), check_orb)
    run("D8 ai peek", settled_of("ai_peek", "peek"), check_ai_peek)
    run("D9 flanks beside music (np_start)", settled_of("np_start", "activity"), check_flanks)
    run("D9 flanks beside music (np_pause)", settled_of("np_pause", "activity"), check_flanks)
    run("D9 flanks beside the track peek (np_track)", settled_of("np_track", "peek"), check_flanks)

    for line in failures:
        print("FAIL", line)
    print("visual-check:", "FAIL" if failures else "OK")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
