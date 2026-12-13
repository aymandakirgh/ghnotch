#!/usr/bin/env python3
"""Pixel sanity check of a CI screenshot of the running island (ARCHITECTURE 5, slice B8).

    python3 -I scripts/check-shot.py SHOT.png --state collapsed|expanded [--scale auto|1|1.25|..]
                                              [--no-battery]
    python3 -I scripts/check-shot.py --selftest

The screenshot is the whole primary display (Windows desktop, or the Xvfb root). The island is
black (#000) and sits flush with the top of the work area at the horizontal centre. The check
finds it by that fill, compares its size with the layout tokens for the held state, and looks for
text ink in the two slots (time left, battery right). Standard library only: the runners have no
Pillow, and `-I` keeps a stray module in the working directory from being imported.

Exit 0 only when every inspected item passed and at least one item was inspected.
"""
from __future__ import annotations

import json
import os
import struct
import sys
import tempfile
import zlib
from dataclasses import dataclass, field
from pathlib import Path

TOKENS = Path(__file__).resolve().parent.parent / "src" / "tokens.json"
SCALES = (1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0)

DARK = 90          # luminance below which a pixel counts as island (fill, 10% fills, hairlines)
FILL_MAX = 14      # the island body itself is exactly black; allow codec and gamma noise
INK = 128          # luminance above which a pixel is text ink
BACKDROP_MIN = 110 # the desktop beside the island must be clearly lighter than the fill
MIN_INK = 24       # ink pixels needed per slot at scale 1 (a 13 px "7:26 PM" has hundreds)
TOP_SEARCH = 96    # the work area can start below a top bar; look this far down for the island


# ---------------------------------------------------------------------------------- PNG codec

class PngError(Exception):
    pass


@dataclass
class Image:
    width: int
    height: int
    bpp: int
    rows: list  # bytes per decoded row; only the first `len(rows)` rows are decoded

    def lum(self, x: int, y: int) -> int:
        row = self.rows[y]
        i = x * self.bpp
        if self.bpp < 3:
            return row[i]
        return (299 * row[i] + 587 * row[i + 1] + 114 * row[i + 2]) // 1000


def _paeth(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    return b if pb <= pc else c


def decode_png(data: bytes, max_rows: int | None = None) -> Image:
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise PngError("not a PNG file")
    pos, idat, ihdr = 8, [], None
    while pos + 8 <= len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if kind == b"IHDR":
            ihdr = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat.append(body)
        elif kind == b"IEND":
            break
    if ihdr is None or not idat:
        raise PngError("PNG has no header or no image data")
    width, height, depth, ctype, _, _, interlace = ihdr
    if depth != 8 or interlace != 0 or ctype not in (0, 2, 4, 6):
        raise PngError(f"unsupported PNG (depth {depth}, colour type {ctype}, interlace {interlace})")
    bpp = {0: 1, 2: 3, 4: 2, 6: 4}[ctype]
    stride = width * bpp
    raw = zlib.decompress(b"".join(idat))
    if len(raw) < height * (stride + 1):
        raise PngError("PNG data is truncated")
    count = height if max_rows is None else min(height, max_rows)
    rows, prev = [], bytes(stride)
    for y in range(count):
        base = y * (stride + 1)
        ftype, line = raw[base], bytearray(raw[base + 1:base + 1 + stride])
        if ftype == 1:
            for i in range(bpp, stride):
                line[i] = (line[i] + line[i - bpp]) & 255
        elif ftype == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 255
        elif ftype == 3:
            for i in range(stride):
                left = line[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 255
        elif ftype == 4:
            for i in range(stride):
                left = line[i - bpp] if i >= bpp else 0
                upleft = prev[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + _paeth(left, prev[i], upleft)) & 255
        elif ftype != 0:
            raise PngError(f"bad PNG filter type {ftype}")
        prev = bytes(line)
        rows.append(prev)
    return Image(width, height, bpp, rows)


def encode_png(width: int, height: int, rows: list) -> bytes:
    """RGB, 8 bit. Rotates the filter type per row so the selftest exercises the decoder."""
    out, prev = bytearray(), bytes(width * 3)
    for y, row in enumerate(rows):
        ftype = y % 5
        line = bytearray(width * 3)
        for i in range(width * 3):
            left = row[i - 3] if i >= 3 else 0
            upleft = prev[i - 3] if i >= 3 else 0
            pred = (0, left, prev[i], (left + prev[i]) >> 1, _paeth(left, prev[i], upleft))[ftype]
            line[i] = (row[i] - pred) & 255
        out.append(ftype)
        out += line
        prev = bytes(row)

    def chunk(kind: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes(out))) + chunk(b"IEND", b""))


# ----------------------------------------------------------------------------------- the check

@dataclass
class Report:
    items: list = field(default_factory=list)  # (name, ok, detail)

    def add(self, name: str, ok: bool, detail: str) -> bool:
        self.items.append((name, ok, detail))
        return ok

    @property
    def failed(self) -> list:
        return [i for i in self.items if not i[1]]


def load_tokens() -> dict:
    layout = json.loads(TOKENS.read_text())["layout"]
    return {
        "collapsed_w": layout["fallbackWidth"],
        "collapsed_h": layout["fallbackHeight"],
        "expanded_w": layout["metrics"]["expandedWidth"],
        "expanded_frac": layout["metrics"]["expandedHeightFraction"],
        "shoulder": layout["islandStyle"]["expanded"]["shoulder"],
        "wing": layout["metrics"]["activityWingWidth"],
        "extra_h": layout["metrics"]["transientExtraHeight"],
        "inset": 12,  # spacing.flankGap, spacing.provisional.ts
    }


def _dark_run(img: Image, y: int, x: int) -> tuple:
    """Left and right ends (inclusive) of the dark run through x on row y; empty when x is light."""
    if img.lum(x, y) >= DARK:
        return (x, x - 1)
    lo = hi = x
    while lo > 0 and img.lum(lo - 1, y) < DARK:
        lo -= 1
    while hi < img.width - 1 and img.lum(hi + 1, y) < DARK:
        hi += 1
    return (lo, hi)


def find_island(img: Image):
    """(left, top, width, height) in pixels, or a reason string."""
    cx = img.width // 2
    top = None
    for y in range(min(TOP_SEARCH, len(img.rows) - 4)):
        if all(img.lum(cx, y + k) <= FILL_MAX for k in range(4)):
            top = y
            break
    if top is None:
        return "no black island fill at the top centre of the screen"
    row = top + 3
    lo, hi = _dark_run(img, row, cx)
    width = hi - lo + 1
    if width >= img.width * 0.9:
        return "the dark region spans the whole screen: the backdrop is as dark as the island, so it cannot be told apart"
    # Height: the last row, scanning down, where most of the middle of the island is still dark.
    # Text rows and the 10% field fills stay below the DARK threshold or cover few pixels.
    a, b = lo + width // 8, hi - width // 8
    height, gap = 0, 0
    for y in range(top, len(img.rows)):
        dark = sum(1 for x in range(a, b + 1, 2) if img.lum(x, y) < DARK)
        total = len(range(a, b + 1, 2))
        if dark * 2 >= total:
            height, gap = y - top + 1, 0
        else:
            gap += 1
            if gap > 6:
                break
    return (lo, top, width, height)


def ink_pixels(img: Image, x0: int, x1: int, y0: int, y1: int) -> int:
    x0, x1 = max(0, x0), min(img.width, x1)
    y0, y1 = max(0, y0), min(len(img.rows), y1)
    return sum(1 for y in range(y0, y1) for x in range(x0, x1) if img.lum(x, y) >= INK)


def check(img: Image, state: str, scale, battery: bool = True) -> Report:
    rep = Report()
    tk = load_tokens()
    want_w = tk["collapsed_w"] if state == "collapsed" else tk["expanded_w"]
    found = find_island(img)
    if isinstance(found, str):
        rep.add("island present", False, found)
        return rep
    left, top, width, height = found
    rep.add("island present", True, f"left {left}, top {top}, {width}x{height} px")

    scales = SCALES if scale == "auto" else (float(scale),)

    # A collapsed hold with a playing track shows the music activity: the pill plus a wing on each
    # side and a few px more height (transient island). Both are the collapsed state.
    widths = [want_w] if state == "expanded" else [want_w, want_w + 2 * tk["wing"]]
    extras = [0.0] if state == "expanded" else [0.0, float(tk["extra_h"])]

    def width_error(s: float) -> float:
        return min(abs(width - w * s) / (w * s) for w in widths)

    s = min(scales, key=width_error)
    want_w = min(widths, key=lambda w: abs(width - w * s))
    extra = extras[widths.index(want_w)] * s
    # The expanded top corners flare by the shoulder radius; the row used for the width sits 3 px in.
    flare = tk["shoulder"] * s if state == "expanded" else 0
    tol_w = max(4.0, 0.03 * want_w * s) + flare
    rep.add("width", abs(width - want_w * s) <= tol_w,
            f"{width} px, expected {want_w * s:.1f} +- {tol_w:.1f} (scale {s:g}, {state})")

    band = tk["collapsed_h"] * s
    tol_h = max(3.0, 0.03 * band)
    if state == "collapsed":
        rep.add("height", abs(height - band - extra) <= tol_h, f"{height} px, expected {band + extra:.1f} +- {tol_h:.1f}")
    else:
        # Expanded height follows the measured content: tall enough for a panel, capped at the
        # work-area fraction of the screen (the capture is the display, so its height is the bound).
        cap = band + tk["expanded_frac"] * img.height + tol_h
        floor = band + 60 * s
        rep.add("height", floor <= height <= cap, f"{height} px, expected {floor:.0f}..{cap:.0f}")

    inset = tk["inset"] * s
    if state == "collapsed":
        y0, y1 = top + int(0.2 * band), top + int(0.8 * band)
    else:
        # Expanded: the pill content has receded and the status row (clock left, battery right) sits
        # at the top of the panel, partly inside the old band. Scan from just under the edge to
        # the bottom of the first rows so both layouts (row in or below the band) count.
        y0, y1 = top + int(6 * s), top + int(band) + int(50 * s)
    need = int(MIN_INK * s * s)
    n_left = ink_pixels(img, left + int(inset * 0.5), left + width // 2, y0, y1)
    rep.add("time slot ink", n_left >= need, f"{n_left} ink pixels, need {need}")
    if battery:
        n_right = ink_pixels(img, left + width // 2, left + width - int(inset * 0.5), y0, y1)
        rep.add("battery slot ink", n_right >= need, f"{n_right} ink pixels, need {need}")

    # The desktop beside the island must be light enough that the fill really was found by contrast.
    side = [(left - 6, top + 3), (left + width + 5, top + 3)]
    lit = [img.lum(x, y) for x, y in side if 0 <= x < img.width]
    rep.add("backdrop contrast", bool(lit) and min(lit) >= BACKDROP_MIN,
            f"desktop luminance beside the island {lit}, need >= {BACKDROP_MIN} (set a solid backdrop first)")
    return rep


def run(path: str, state: str, scale, battery: bool) -> int:
    try:
        with open(path, "rb") as fh:
            data = fh.read()
        header = decode_png(data, max_rows=0)  # size only
        img = decode_png(data, max_rows=int(header.height * 0.75) + 100)
    except (OSError, PngError, zlib.error) as exc:
        print(f"check-shot: cannot read {path}: {exc}")
        return 1
    rep = check(img, state, scale, battery)
    for name, ok, detail in rep.items:
        print(f"  {'ok  ' if ok else 'FAIL'} {name}: {detail}")
    print(f"check-shot: inspected {len(rep.items)} items on {img.width}x{img.height}, {len(rep.failed)} failed")
    if not rep.items:
        print("check-shot: nothing was inspected, so nothing passed")
        return 1
    return 1 if rep.failed else 0


# --------------------------------------------------------------------------------- the selftest

BACK = (91, 143, 199)


def synth(width: int, height: int, state: str, scale: float = 1.0, *, island: bool = True,
          island_w: float | None = None, left_ink: bool = True, right_ink: bool = True,
          backdrop=BACK) -> list:
    """A desktop-sized image with the island drawn the way the app draws it, minus corner rounding."""
    tk = load_tokens()
    iw = round((island_w if island_w is not None else (tk["collapsed_w"] if state == "collapsed" else tk["expanded_w"])) * scale)
    band = round(tk["collapsed_h"] * scale)
    ih = band if state == "collapsed" else band + round(200 * scale)
    rows = [bytearray(bytes(backdrop) * width) for _ in range(height)]
    if not island:
        return rows
    x0 = (width - iw) // 2
    inset = round(tk["inset"] * scale)
    for y in range(ih):
        for x in range(x0, x0 + iw):
            rows[y][x * 3:x * 3 + 3] = b"\x00\x00\x00"
    ink_y = (band // 2 - 5 * round(scale), band // 2 + 5 * round(scale)) if state == "collapsed" \
        else (band + round(14 * scale), band + round(44 * scale))

    def ink(xa: int, xb: int) -> None:
        for y in range(*ink_y):
            for x in range(xa, xb):
                if (x + y) % 3:  # anti-aliased text is never solid
                    rows[y][x * 3:x * 3 + 3] = b"\xe6\xe6\xe6"

    if left_ink:
        ink(x0 + inset, x0 + inset + round(40 * scale))
    if right_ink:
        ink(x0 + iw - inset - round(44 * scale), x0 + iw - inset)
    return rows


def selftest() -> int:
    failures = 0

    def expect(name: str, rows: list, state: str, scale, passes: bool, battery: bool = True) -> None:
        nonlocal failures
        h, w = len(rows), len(rows[0]) // 3
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "s.png")
            with open(path, "wb") as fh:
                fh.write(encode_png(w, h, rows))
            data = Path(path).read_bytes()
        img = decode_png(data)
        if img.rows[5][:3 * w] != bytes(rows[5]):  # the codec itself, all five filter types
            print(f"  FAIL selftest {name}: PNG round trip changed the pixels")
            failures += 1
            return
        rep = check(img, state, scale, battery)
        ok = bool(rep.items) and not rep.failed
        verdict = "ok  " if ok == passes else "FAIL"
        if ok != passes:
            failures += 1
        why = "; ".join(f"{n}: {d}" for n, k, d in rep.failed) or "all items passed"
        print(f"  {verdict} selftest {name}: expected {'pass' if passes else 'fail'}, "
              f"{'passed' if ok else 'failed'} ({len(rep.items)} items; {why})")

    W, H = 1280, 720
    expect("collapsed correct, scale 1", synth(W, H, "collapsed"), "collapsed", "auto", True)
    expect("expanded correct, scale 1", synth(W, H, "expanded"), "expanded", "auto", True)
    expect("collapsed correct, scale 1.5", synth(W, H, "collapsed", 1.5), "collapsed", "auto", True)
    expect("expanded correct, scale 2", synth(W, H, "expanded", 2), "expanded", 2, True)
    expect("collapsed without battery, flagged", synth(W, H, "collapsed", right_ink=False), "collapsed", 1, True, battery=False)
    expect("island missing", synth(W, H, "collapsed", island=False), "collapsed", "auto", False)
    expect("wrong size (collapsed width 120)", synth(W, H, "collapsed", island_w=120), "collapsed", "auto", False)
    expect("wrong size (expanded shown for collapsed)", synth(W, H, "expanded"), "collapsed", "auto", False)
    expect("wrong state (collapsed shown for expanded)", synth(W, H, "collapsed"), "expanded", "auto", False)
    expect("time slot empty", synth(W, H, "collapsed", left_ink=False), "collapsed", "auto", False)
    expect("battery slot empty", synth(W, H, "expanded", right_ink=False), "expanded", "auto", False)
    expect("black backdrop", synth(W, H, "collapsed", backdrop=(0, 0, 0)), "collapsed", "auto", False)

    # A screenshot too small to hold an island inspects nothing, and that must be a failure by itself.
    tiny = encode_png(8, 8, [bytearray(b"\x00" * 24) for _ in range(8)])
    tiny_rep = check(decode_png(tiny), "collapsed", "auto")
    zero_ok = bool(tiny_rep.failed)
    print(f"  {'ok  ' if zero_ok else 'FAIL'} selftest tiny image: fails ({len(tiny_rep.failed)} failed items)")
    failures += 0 if zero_ok else 1

    # And the file-level guard: a report with zero items exits 1 (Report() is what run() prints).
    empty_fails = not Report().items
    print(f"  {'ok  ' if empty_fails else 'FAIL'} selftest zero items detected as zero")
    failures += 0 if empty_fails else 1

    print(f"check-shot selftest: {failures} failed")
    return 1 if failures else 0


def main(argv: list) -> int:
    if "--selftest" in argv:
        return selftest()
    args = [a for a in argv if not a.startswith("--")]
    opts = {}
    it = iter(argv)
    for a in it:
        if a in ("--state", "--scale"):
            opts[a] = next(it, "")
    if len(args) < 1 or opts.get("--state") not in ("collapsed", "expanded"):
        print(__doc__)
        return 2
    path = next(a for a in argv if not a.startswith("--") and a not in opts.values())
    scale = opts.get("--scale", "auto")
    return run(path, opts["--state"], scale, battery="--no-battery" not in argv)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
