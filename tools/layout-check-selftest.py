#!/usr/bin/env python3
"""Self-test of tools/layout-check.py on synthetic sidecars (run via layout-check-selftest.sh).

Builds snapshots with numpy: a black island, white blocks standing in for text, probes in the
JSON, at places chosen so every rule is satisfied. Then it asserts the checker:
  - passes the correct layout, and every rule inspected something;
  - fails L1 when the column is shifted 4 px, L2 when the island is 4 pt taller, L7 when a flank
    sits 4 pt further out;
  - reports a probe whose ink was erased as invisible and fails the required check, and does not
    let it count as a pass;
  - exits 1 with "inspected 0" on an empty directory.
Usage: python3 -I tools/layout-check-selftest.py <scratch-dir>
"""
import json
import subprocess
import sys
import zlib
from pathlib import Path

import numpy as np

CHECK = Path(__file__).resolve().parent / "layout-check.py"
S = 2          # scale
W, H = 400, 400
BAND = 33.5
ASC = {"clock": 22.0, "date": 10.0, "pct": 12.0, "head": 10.0}


class Canvas:
    def __init__(self):
        self.px = np.zeros((H * S, W * S, 4), dtype=np.uint8)  # premultiplied RGBA
        self.probes = {}

    def island(self, x0, x1, y1):
        self.px[: int(y1 * S), int(x0 * S): int(x1 * S)] = (0, 0, 0, 255)

    def block(self, x0, x1, y0, y1, value=235, alpha=255):
        self.px[int(y0 * S): int(y1 * S), int(x0 * S): int(x1 * S)] = (value, value, value, alpha)

    def probe(self, pid, kind, rect, ink=True, font=None, ink_alpha=255, ink_rect=None):
        x, y, w, h = rect
        entry = {"rect": [x, y, w, h], "kind": kind}
        if font:
            entry.update({"ascender": font[0], "descent": font[1], "capHeight": font[2]})
        self.probes[pid] = entry
        if kind == "box":
            if pid.startswith("divider"):
                self.block(x, x + w, y, y + h, value=30)
            elif ink:
                self.block(x, x + w, y, y + h, value=20)
        elif ink:
            ix = ink_rect or (x, x + w, y, y + h)
            self.block(*ix, alpha=ink_alpha)

    def write(self, directory: Path, name: str, state: str):
        step = name.split("_", 1)[1].rsplit("_", 1)[0]
        (directory / step).mkdir(parents=True, exist_ok=True)
        base = directory / step / name
        rows = self.px.reshape(H * S, W * S * 4)
        # Raw deflate, as the app writes it.
        comp = zlib.compressobj(wbits=-15)
        base.with_suffix(".rgba").write_bytes(comp.compress(rows.tobytes()) + comp.flush())
        base.with_suffix(".json").write_text(json.dumps({
            "scale": S, "width": W * S, "height": H * S, "bytesPerRow": W * S * 4, "state": state,
            "notchWidth": 185.0, "notchHeight": BAND, "hasNotch": True, "probes": self.probes}))


def expanded(directory: Path, name: str, answer=False, shift_column=0.0, extra_bottom=0.0, erase=(),
             stacked_actions=False):
    c = Canvas()
    dy = 50.0 if answer else 0.0
    bottom = 309.0 + dy + extra_bottom
    c.island(10, 390, bottom)
    x0, x1 = 26.0 + shift_column, 374.0 + shift_column
    w = x1 - x0
    c.probe("cmd.field", "box", (x0, 40, w, 30))
    c.probe("cmd.fieldIcon", "symbol", (x0 + 10, 48, 10, 14))
    c.probe("cmd.fieldText", "text", (x0 + 26, 48, 200, 14), font=(10.0, 3.0, 8.0))
    if answer:
        c.probe("cmd.badge", "symbol", (x0 + 12, 82, 6, 6))
        c.probe("cmd.answer", "window", (x0 + 26, 78, 300, 42), ink_rect=(x0 + 26, x0 + 326, 84, 120))
        # Copy and Stop side by side on the badge's line, or (mutation) one above the other.
        c.probe("cmd.actions", "symbol", (x1 - 44, 76 if stacked_actions else 79, 38, 30 if stacked_actions else 12))
    c.probe("divider.0", "box", (x0, 82 + dy, w, 1))
    c.probe("cal.header", "text", (x0, 95 + dy, 40, 14), font=(ASC["head"], 3.0, 7.5))
    c.probe("cal.hint", "symbol", (x0, 113 + dy, 200, 14))
    c.probe("divider.1", "box", (x0, 139 + dy, w, 1))
    c.probe("shelf.header", "text", (x0, 152 + dy, 36, 14), font=(ASC["head"], 3.0, 7.5))
    c.probe("shelf.box", "box", (x0, 170 + dy, w, 56))
    c.probe("divider.2", "box", (x0, 238 + dy, w, 1))
    c.probe("status.clock", "text", (x0, 251 + dy, 80, 22), font=(ASC["clock"], 6.0, 19.7))
    c.probe("status.date", "text", (x0, 275 + dy, 110, 14), font=(ASC["date"], 3.0, 7.7))
    base = 251 + dy + ASC["clock"]
    c.probe("status.batteryText", "text", (x1 - 60, base - ASC["pct"], 28, 16), font=(ASC["pct"], 3.0, 9.0))
    c.probe("status.gear", "symbol", (x1 - 17, base - 4.5 - 7, 17, 14))
    c.probe("panel.column", "box", (x0, 40, w, 247 + dy), ink=False)
    for pid in erase:
        x, y, w_, h_ = c.probes[pid]["rect"]
        c.px[int(y * S): int((y + h_) * S), int(x * S): int((x + w_) * S)] = (0, 0, 0, 255)
    c.write(directory, name, "expanded")


def card(directory: Path, name: str, art_gap=12.0):
    """The Now Playing card: art, title column, scrubber with its labels, transport row."""
    c = Canvas()
    c.island(10, 390, 300)
    x0, x1 = 26.0, 374.0
    c.probe("panel.column", "box", (x0, 40, x1 - x0, 240), ink=False)
    c.probe("np.art", "box", (x0, 60, 64, 64))
    c.probe("np.title", "box", (x0 + 64 + art_gap, 62, 200, 17))
    c.probe("np.bar", "box", (x0, 135, x1 - x0, 22.8))
    c.probe("np.controls", "box", (x0, 165.8, x1 - x0, 24))
    c.write(directory, name, "expanded")


def flanks(c, island_x0, island_x1, gap_left=12.5, gap_right=12.5):
    centre = BAND / 2
    c.probe("flank.time", "text", (island_x0 - gap_left - 40, centre - 5.5, 40, 11), font=(10.0, 3.0, 11.0),
            ink_alpha=235)
    c.probe("flank.battery", "symbol", (island_x1 + gap_right, centre - 5.5, 40, 11), ink_alpha=235)


def collapsed(directory: Path, name, state="collapsed", gap_left=12.5, gap_right=12.5, wings=False, peek=False):
    c = Canvas()
    if state == "collapsed":
        x0, x1, bottom = 107.5, 292.5, BAND
    else:
        x0, x1, bottom = 80.0, 320.0, BAND + (48 if peek else 0)
    c.island(x0, x1, bottom)
    flanks(c, x0, x1, gap_left, gap_right)
    if wings:
        c.probe("wing.leading", "box", (x0 + 12, 5.75, 22, 22))
        c.probe("wing.trailing", "symbol", (x1 - 12 - 25, 8.75, 25, 16))
    if peek:
        c.probe("peek.art", "box", (x0 + 12, BAND + 8, 28, 28))
        c.probe("peek.title", "box", (x0 + 12 + 28 + 8, BAND + 8, 100, 13))
        c.probe("peek.subtitle", "box", (x0 + 12 + 28 + 8, BAND + 23, 100, 13))
    c.write(directory, name, state if state != "collapsed" else "collapsed")


def build(directory: Path, **mutations):
    # The checker only trusts captures in a held/ directory (they waited for the state to rest).
    directory = directory / "held"
    directory.mkdir(parents=True, exist_ok=True)
    expanded(directory, "001_open_1500", shift_column=mutations.get("shift", 0.0),
             extra_bottom=mutations.get("extra_bottom", 0.0), erase=mutations.get("erase", ()))
    expanded(directory, "002_ai_streaming_1900", answer=True, stacked_actions=mutations.get("stacked", False))
    card(directory, "006_np_card_1500", art_gap=mutations.get("art_gap", 12.0))
    collapsed(directory, "003_retract_1500", gap_left=mutations.get("gap_left", 12.5))
    collapsed(directory, "004_np_start_1500", state="activity", wings=True)
    collapsed(directory, "005_np_track_1500", state="peek", wings=False, peek=True)


def run(directory: Path):
    result = subprocess.run([sys.executable, "-I", str(CHECK), str(directory)], capture_output=True, text=True)
    return result.returncode, result.stdout


def main():
    scratch = Path(sys.argv[1])
    failures = []

    def expect(cond, message):
        print(("ok   " if cond else "FAIL ") + message)
        if not cond:
            failures.append(message)

    good = scratch / "good"
    build(good)
    code, out = run(good)
    print(out)
    expect(code == 0, "the correct layout exits 0")
    for rule in ("R", "L1", "L2", "L3", "L4", "L5", "L6", "L7", "L8", "L9", "L10"):
        line = next((ln for ln in out.splitlines() if ln.startswith(rule + " ")), "")
        expect(" 0 failures" in line and "inspected 0 " not in line and ", 0 measurements" not in line,
               f"{rule} passes and inspected something: {line.strip()}")

    for label, mutation, rule in (("column shifted 4 px", {"shift": 2.0}, "L1"),
                                  ("island 4 pt taller", {"extra_bottom": 4.0}, "L2"),
                                  ("left flank 4 pt further out", {"gap_left": 16.5}, "L7"),
                                  ("Copy stacked over Stop", {"stacked": True}, "L9"),
                                  ("art 8 pt too close to the title", {"art_gap": 4.0}, "L10")):
        bad = scratch / ("bad_" + rule)
        build(bad, **mutation)
        code, out = run(bad)
        expect(code == 1 and f"FAIL {rule} " in out, f"{label} fails {rule}")

    bad = scratch / "bad_invisible"
    build(bad, erase=("status.gear",))
    code, out = run(bad)
    expect(code == 1 and "status.gear invisible" in out, "an erased probe is reported invisible and fails R")
    expect("FAIL L3" not in out or "gear" not in out.split("FAIL L3", 1)[1].split("\n", 1)[0],
           "an invisible probe is not measured as a defect by the rule that uses it")

    empty = scratch / "empty"
    empty.mkdir(parents=True, exist_ok=True)
    code, out = run(empty)
    expect(code == 1 and "inspected 0" in out, "an empty directory exits 1 with 'inspected 0'")

    print(f"selftest: {'FAILED' if failures else 'passed'}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
