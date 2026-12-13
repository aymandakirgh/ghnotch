"""Sidecar loader shared by the layout checks: a snapshot's own pixels plus its probes.

Each `<seq>_<step>_<ms>.png` written by DEBUG `--snapshot` has a `.rgba` sidecar (the island's
pixels before the wallpaper, deflate-compressed, premultiplied) and a `.json` sidecar (pixel
size, state, notch metrics, and since v0.6 the `probes` the views reported). `tools/visual-check.py`
keeps its own copy of the pixel half; this module is the one the layout gate reads.
"""
import json
import re
import zlib
from pathlib import Path

import numpy as np

NAME = re.compile(r"^(\d+)_(.+)_(\d+)$")
INK_MIN = 64      # an ink pixel: brightest premultiplied channel at least this (text >= 97, fills <= 41).
#                  Text over the transparent flanks is alpha 235, so alpha is not part of the test.
BOX_MIN = 10      # a box is present when any pixel in its rect is at least this bright


class Snap:
    def __init__(self, json_path: Path):
        match = NAME.match(json_path.stem)
        self.path = json_path
        self.step = match.group(2) if match else json_path.stem
        self.ms = int(match.group(3)) if match else 0
        self.meta = json.loads(json_path.read_text())
        self.scale = self.meta["scale"]
        self.w, self.h = self.meta["width"], self.meta["height"]
        self.state = self.meta.get("state", "")
        self.probes = self.meta.get("probes", {})
        rgba = json_path.with_suffix(".rgba")
        raw = zlib.decompress(rgba.read_bytes(), -15)
        rows = np.frombuffer(raw, dtype=np.uint8).reshape(self.h, self.meta["bytesPerRow"])
        px = rows[:, : self.w * 4].reshape(self.h, self.w, 4).astype(np.int16)
        self.alpha = px[:, :, 3]
        self.rgb = px[:, :, :3]
        self.maxc = self.rgb.max(axis=2)
        self.luma = 0.299 * self.rgb[:, :, 0] + 0.587 * self.rgb[:, :, 1] + 0.114 * self.rgb[:, :, 2]
        self.ink = self.maxc >= INK_MIN
        self.lit = self.maxc >= BOX_MIN
        self.band = self.meta.get("notchHeight", 0.0)

    @property
    def label(self) -> str:
        return self.path.stem

    def px(self, pt: float) -> int:
        return int(round(pt * self.scale))

    def island(self):
        """(x0, x1, y0, y1) in points of the island, or None.

        The island's fill is opaque; its shadow and the wallpaper gap around it are not, so the
        opaque run through the panel centre is the island. It is read 4 pt down, below the top
        shoulder that flares outward (the first 2 pt are 3 to 6 pt wider). Time and battery sit
        beside the island with a transparent gap, so they never join the run. Bottom: the last
        opaque row at the centre column."""
        s = self.scale
        mid = self.w // 2
        column = self.alpha[:, mid] >= 250
        if not column.any():
            return None
        row = self.alpha[min(self.h - 1, int(4 * s))] >= 250
        if not row[mid]:
            return None
        x0 = mid
        while x0 > 0 and row[x0 - 1]:
            x0 -= 1
        x1 = mid
        while x1 < self.w - 1 and row[x1 + 1]:
            x1 += 1
        return x0 / s, (x1 + 1) / s, 0.0, (int(np.nonzero(column)[0].max()) + 1) / s

    def probe_state(self, pid: str):
        """(class, data): class is absent, stale, invisible or measured.

        measured: `data` has `ink` (x0, x1, y0, y1) in points (the ink bbox, or the rect for a
        box), `rect`, `kind`, and font metrics when the view gave them."""
        entry = self.probes.get(pid)
        if entry is None:
            return "absent", None
        x, y, w, h = entry["rect"]
        s = self.scale
        if x + w <= 0 or y + h <= 0 or x >= self.w / s or y >= self.h / s or w <= 0 or h <= 0:
            return "stale", None
        kind = entry["kind"]
        data = {"rect": (x, x + w, y, y + h), "kind": kind, "id": pid}
        for key in ("ascender", "descent", "capHeight", "baselineFirst", "baselineLast"):
            if key in entry:
                data[key] = entry[key]
        grow = 1.0 if kind in ("text", "symbol") else 0.0
        x0, x1 = max(0, self.px(x - grow)), min(self.w, self.px(x + w + grow))
        y0, y1 = max(0, self.px(y - grow)), min(self.h, self.px(y + h + grow))
        if kind == "box":
            if not self.lit[y0:y1, x0:x1].any():
                return "invisible", data
            data["ink"] = data["rect"]
            return "measured", data
        region = self.ink[y0:y1, x0:x1]
        if not region.any():
            return "invisible", data
        ys, xs = np.nonzero(region)
        data["ink"] = ((x0 + xs.min()) / s, (x0 + xs.max() + 1) / s,
                       (y0 + ys.min()) / s, (y0 + ys.max() + 1) / s)
        return "measured", data


def load_dir(directory: Path):
    """Every snapshot sidecar under `directory` (the full run and held/<step>/)."""
    snaps = []
    for path in sorted(directory.rglob("*.json")):
        if not path.with_suffix(".rgba").exists():
            continue
        snaps.append(Snap(path))
    return snaps
