#!/usr/bin/env python3
"""Layout gate: measures spacing on the snapshots `tools/snapshot.sh` writes (DEBUG `--snapshot`).

The app reports where each probed view sits (`layoutProbe`, in the `.json` sidecar); this
checker measures the ink (or the box) at that place. A rule prints how many snapshots and
measurements it inspected, and fails when either is zero: a gate that inspects nothing passes
anything, which is how a past pixel gate once mistook hidden nodes for results.

Every probe is first classified: measured (ink or box found), invisible (rect present, no ink:
hidden, faded, clipped), absent (not in the sidecar), stale (rect outside the panel). Rules use
measured probes only. `tools/layout-spec.json` lists per step the probes that MUST be measured.

  R  required probes measured, per step
  L1 expanded: the column sits `panelSide` from the island on both sides, left = right
  L2 expanded: island bottom minus the date baseline is `panelBottom`
  L3 expanded: clock and battery % share a baseline (0.5 pt), the gear is centred on the % (1 pt)
  L4 expanded: divider to next ink, last baseline to divider (`section`), header to content (`header`)
  L5 every snapshot: ink inside the island, no thin row of ink cut at a scroll window edge
  L6 every snapshot: leaf probes' ink does not overlap
  L7 collapsed, activity, peek, hud: ink gap to the island 12..13 pt each side, equal within 1, caps centred on the band
  L8 activity, peek: content `islandInset` from the island sides and bottom
  L9 expanded with an answer: badge centred under the field icon, answer starts at the field text,
     Copy and Stop one row on the badge's line
  L10 Now Playing card: art to title column `group`, scrubber to transport row `header`

Usage: python3 -I tools/layout-check.py <snapshot-dir>      exits 1 on any failure
"""
import json
import re
import sys
from collections import OrderedDict
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "lib"))
import numpy as np  # noqa: E402
from snapshot_io import load_dir  # noqa: E402

SPACING_SWIFT = HERE.parent / "gh-notch" / "Notch" / "NotchSpacing.swift"
# `static let name: CGFloat = 12` or an alias of another token (`static let panelSide: CGFloat = l`).
TOKEN = re.compile(r"^\s*static let (\w+): CGFloat = ([0-9.]+|\w+)\s*(?://.*)?$", re.M)


def read_tokens(text):
    raw = dict(TOKEN.findall(text))
    tokens = {}
    for name, value in raw.items():
        seen = set()
        while not re.fullmatch(r"[0-9.]+", value):
            if value in seen or value not in raw:
                raise SystemExit(f"NotchSpacing.{name}: cannot resolve '{value}'")
            seen.add(value)
            value = raw[value]
        tokens[name] = float(value)
    return tokens


def load_spec():
    """Every number comes from NotchSpacing.swift, the one source; layout-spec.json only names
    the tokens the rules use and fails the gate when one is missing from the Swift file."""
    spec = json.loads((HERE / "layout-spec.json").read_text())
    if not SPACING_SWIFT.exists():
        raise SystemExit(f"FAIL: {SPACING_SWIFT} does not exist, the gate has no tokens")
    found = read_tokens(SPACING_SWIFT.read_text())
    missing = [name for name in spec["tokenNames"] if name not in found]
    if missing:
        raise SystemExit(f"FAIL: NotchSpacing.swift lacks the token(s) {', '.join(missing)}")
    tokens = {name: found[name] for name in spec["tokenNames"]}
    return spec, tokens, "gh-notch/Notch/NotchSpacing.swift"


class Rule:
    def __init__(self, name, title):
        self.name, self.title = name, title
        self.snapshots = set()
        self.measurements = 0
        self.failures = OrderedDict()  # (step, message) -> [first label, count]

    def inspect(self, snap):
        self.snapshots.add(snap.label)

    def measure(self, n=1):
        self.measurements += n

    def fail(self, snap, message):
        key = (snap.step, message)
        if key in self.failures:
            self.failures[key][1] += 1
        else:
            self.failures[key] = [snap.label, 1]

    @property
    def broken(self):
        return bool(self.failures) or not self.snapshots or not self.measurements

    def report(self, out):
        out.append(f"{self.name} {self.title}: inspected {len(self.snapshots)} snapshots, "
                   f"{self.measurements} measurements, {len(self.failures)} failures")
        if not self.snapshots or not self.measurements:
            out.append(f"  FAIL {self.name}: inspected zero, the rule proves nothing")
        for (step, message), (label, count) in self.failures.items():
            more = f" (x{count})" if count > 1 else ""
            out.append(f"  FAIL {self.name} {step}/{label}: {message}{more}")


def top_of(p):
    return p["ink"][2]


def bottom_of(p):
    """The last baseline of a text probe, else the ink or box bottom. The baseline is the one
    SwiftUI laid the text out on (reported by the probe); font metrics are the fallback. A
    scroll window of text counts its last line's baseline too, so descenders do not move it."""
    if p["kind"] == "text" and "baselineLast" in p:
        return p["rect"][2] + p["baselineLast"]
    if p["kind"] == "text" and "ascender" in p:
        return p["rect"][2] + p["ascender"]
    if p["kind"] == "window" and "descent" in p:
        return p["rect"][3] - p["descent"]
    return p["ink"][3]


def baseline_first(p):
    if "baselineFirst" in p:
        return p["rect"][2] + p["baselineFirst"]
    return p["rect"][2] + p["ascender"]


def fmt(v):
    return f"{v:.1f}"


class Checker:
    def __init__(self, directory):
        self.spec, self.tokens, self.origin = load_spec()
        self.skip = set(self.spec["skipSteps"])
        self.settled_ms = self.spec["settledMs"]
        self.plain_ok = set(self.spec["settledAt700"])
        self.snaps = [s for s in load_dir(directory) if s.step not in self.skip and self.settled(s)]
        self.all_count = len(load_dir(directory))
        self.rules = OrderedDict((n, Rule(n, t)) for n, t in [
            ("R", "required probes"), ("L1", "inset symmetry"), ("L2", "bottom"), ("L3", "baselines"),
            ("L4", "rhythm"), ("L5", "clipping"), ("L6", "overlap"), ("L7", "flanks"),
            ("L8", "small islands"), ("L9", "columns"), ("L10", "card")])

    def settled(self, snap):
        """Held captures (1.5 s and later) are settled. A plain step is caught at 0.7 s, mid-spring
        for most, so only the steps listed in `settledAt700` count from there."""
        settled_ms = self.spec.get("settledAfter", {}).get(snap.step, self.settled_ms)
        # Only the step a held run waits on has rested: the run replays the steps before it, and
        # on a slow machine one of those lands late, already on its way to the next step.
        held = "held" in snap.path.parts and snap.path.parent.name == snap.step
        return (held and snap.ms >= settled_ms) or (snap.step in self.plain_ok and snap.ms >= 690)

    def probe(self, snap, pid):
        cls, data = snap.probe_state(pid)
        return data if cls == "measured" else None

    def run(self):
        for snap in self.snaps:
            self.required(snap)
            self.rule_l1(snap)
            self.rule_l2(snap)
            self.rule_l3(snap)
            self.rule_l4(snap)
            self.rule_l5(snap)
            self.rule_l6(snap)
            self.rule_l7(snap)
            self.rule_l8(snap)
            self.rule_l9(snap)
            self.rule_l10(snap)

    # R -----------------------------------------------------------------------------------
    def required(self, snap):
        wanted = self.spec["required"].get(snap.step)
        if not wanted:
            return
        rule = self.rules["R"]
        rule.inspect(snap)
        for pid in wanted:
            cls, _ = snap.probe_state(pid)
            rule.measure()
            if cls != "measured":
                why = {"absent": "absent (not in the sidecar, the view is not drawn)",
                       "invisible": "invisible (hidden, clipped or not rendered)",
                       "stale": "stale (rect outside the panel)"}[cls]
                rule.fail(snap, f"{pid} {why}")

    # L1 ----------------------------------------------------------------------------------
    COLUMN = ("panel.column", "cmd.field", "shelf.box", "np.title", "np.artist", "np.bar", "np.art",
              "status.clock", "status.date", "status.gear", "status.batteryText")

    def expanded(self, snap):
        return snap.state == "expanded"

    def rule_l1(self, snap):
        if not self.expanded(snap):
            return
        rule, island = self.rules["L1"], snap.island()
        if island is None:
            return
        found = [p for pid in self.COLUMN if (p := self.probe(snap, pid))]
        dividers = [p for pid in snap.probes if pid.startswith("divider.") and (p := self.probe(snap, pid))]
        found += dividers
        if not found:
            return
        rule.inspect(snap)
        rule.measure(len(found))
        left = min(p["ink"][0] for p in found) - island[0]
        right = island[1] - max(p["ink"][1] for p in found)
        side = self.tokens["panelSide"]
        if abs(left - side) > 1 or abs(right - side) > 1:
            rule.fail(snap, f"content inset left {fmt(left)} pt, right {fmt(right)} pt, want {fmt(side)}")
        elif abs(left - right) > 1:
            rule.fail(snap, f"inset left {fmt(left)} pt vs right {fmt(right)} pt differ by more than 1")

    # L2 ----------------------------------------------------------------------------------
    def rule_l2(self, snap):
        if not self.expanded(snap):
            return
        island, date = snap.island(), self.probe(snap, "status.date")
        if island is None or date is None or "descent" not in date:
            return
        rule = self.rules["L2"]
        rule.inspect(snap)
        rule.measure()
        gap = island[3] - bottom_of(date)
        want = self.tokens["panelBottom"]
        if abs(gap - want) > 1:
            rule.fail(snap, f"date baseline {fmt(gap)} pt above the island bottom, want {fmt(want)}")

    # L3 ----------------------------------------------------------------------------------
    def rule_l3(self, snap):
        if not self.expanded(snap):
            return
        clock, pct = self.probe(snap, "status.clock"), self.probe(snap, "status.batteryText")
        gear = self.probe(snap, "status.gear")
        if clock is None or pct is None or "ascender" not in clock or "ascender" not in pct:
            return
        rule = self.rules["L3"]
        rule.inspect(snap)
        rule.measure()
        diff = baseline_first(pct) - baseline_first(clock)
        if abs(diff) > 0.5:
            rule.fail(snap, f"battery % baseline {diff:+.1f} pt from the clock baseline, want 0 within 0.5")
        if gear is not None:
            rule.measure()
            cap_centre = baseline_first(pct) - pct["capHeight"] / 2
            gear_centre = (gear["ink"][2] + gear["ink"][3]) / 2
            if abs(gear_centre - cap_centre) > 1:
                rule.fail(snap, f"gear centre {gear_centre - cap_centre:+.1f} pt from the % cap centre, want within 1")

    # L4 ----------------------------------------------------------------------------------
    def rule_l4(self, snap):
        if not self.expanded(snap):
            return
        measured = {}
        for pid in snap.probes:
            if pid == "panel.column":
                continue
            p = self.probe(snap, pid)
            if p:
                measured[pid] = p
        dividers = [p for pid, p in measured.items() if pid.startswith("divider.")]
        if not dividers:
            return
        rule = self.rules["L4"]
        rule.inspect(snap)
        others = {pid: p for pid, p in measured.items() if not pid.startswith("divider.")}
        section, header = self.tokens["section"], self.tokens["header"]
        for div in dividers:
            d_top, d_bottom = div["rect"][2], div["rect"][3]
            below = [(top_of(p), pid) for pid, p in others.items() if top_of(p) >= d_bottom - 0.25]
            above = [(bottom_of(p), pid) for pid, p in others.items() if bottom_of(p) <= d_top + 0.25]
            if below:
                top, pid = min(below)
                rule.measure()
                gap = top - d_bottom
                if abs(gap - section) > 1:
                    rule.fail(snap, f"{div['id']} to first ink ({pid}) {fmt(gap)} pt, want {fmt(section)}")
            if above:
                bottom, pid = max(above)
                rule.measure()
                gap = d_top - bottom
                if abs(gap - section) > 1:
                    rule.fail(snap, f"last baseline or box ({pid}) to {div['id']} {fmt(gap)} pt, want {fmt(section)}")
        for hid in ("cal.header", "shelf.header"):
            head = others.get(hid)
            if head is None or "ascender" not in head:
                continue
            base = baseline_first(head)
            nxt = [(top_of(p), pid) for pid, p in others.items()
                   if pid != hid and top_of(p) >= base + 0.5
                   and p["ink"][0] < head["rect"][1] + 40 and not pid.startswith("status.")]
            if not nxt:
                continue
            top, pid = min(nxt)
            rule.measure()
            gap = top - base
            if abs(gap - header) > 1:
                rule.fail(snap, f"{hid} baseline to first content ({pid}) {fmt(gap)} pt, want {fmt(header)}")

    # L5 ----------------------------------------------------------------------------------
    def rule_l5(self, snap):
        island = snap.island()
        rule = self.rules["L5"]
        if island is None:
            return
        probed = [p for pid in snap.probes if (p := self.probe(snap, pid)) and p["kind"] in ("text", "symbol", "window")]
        # Flank text sits beside the island, not in it; only content in the island is clipped by it.
        probed = [p for p in probed if not p["id"].startswith("flank.")]
        if not probed:
            return
        rule.inspect(snap)
        for p in probed:
            rule.measure()
            x0, x1, y0, y1 = p["ink"]
            if x0 < island[0] + 1 or x1 > island[1] - 1 or y1 > island[3] - 1:
                rule.fail(snap, f"{p['id']} ink {fmt(x0)}..{fmt(x1)} x {fmt(y0)}..{fmt(y1)} reaches the island edge")
            if p["kind"] == "window":
                self.thin_edge_rows(snap, p, rule)

    def thin_edge_rows(self, snap, p, rule):
        s = snap.scale
        rx0, rx1, ry0, ry1 = p["rect"]
        x0, x1 = snap.px(rx0), snap.px(rx1)
        top, bottom = snap.px(ry0), snap.px(ry1)
        rows = snap.ink[top:bottom, x0:x1].any(axis=1)
        if not rows.size:
            return
        for edge, seq in (("top", rows), ("bottom", rows[::-1])):
            if not seq[:2].any():
                continue
            run = 0
            while run < len(seq) and (seq[run] or (run == 0 and seq[1] if len(seq) > 1 else False)):
                run += 1
            if 0 < run < 3:
                rule.fail(snap, f"{p['id']}: {run} px row of ink cut at the window's {edge} edge")

    # L6 ----------------------------------------------------------------------------------
    def rule_l6(self, snap):
        leaves = [p for pid in snap.probes if (p := self.probe(snap, pid)) and p["kind"] in ("text", "symbol")]
        if len(leaves) < 2:
            return
        rule = self.rules["L6"]
        rule.inspect(snap)
        for i, a in enumerate(leaves):
            for b in leaves[i + 1:]:
                rule.measure()
                ox = min(a["ink"][1], b["ink"][1]) - max(a["ink"][0], b["ink"][0])
                oy = min(a["ink"][3], b["ink"][3]) - max(a["ink"][2], b["ink"][2])
                if ox > 0.5 and oy > 0.5:
                    rule.fail(snap, f"{a['id']} and {b['id']} ink overlap by {fmt(ox)} x {fmt(oy)} pt")

    # L7 ----------------------------------------------------------------------------------
    def rule_l7(self, snap):
        if snap.state not in ("collapsed", "activity", "peek", "hud"):
            return
        rule, island = self.rules["L7"], snap.island()
        rule.inspect(snap)
        time, battery = self.probe(snap, "flank.time"), self.probe(snap, "flank.battery")
        for name, p in (("flank.time", time), ("flank.battery", battery)):
            if p is None:
                cls, _ = snap.probe_state(name)
                rule.measure()
                rule.fail(snap, f"{name} {cls}: no time or battery beside the island")
        if island is None or time is None or battery is None:
            return
        rule.measure(3)
        # The gap is measured to the frame of the time and of the battery glyph: the ink of a
        # monospaced digit sits 0.7 to 2.5 pt inside its cell, so an ink gap would move with the
        # last digit of the minute. The ink must still lie inside the frame and no more than
        # 3 pt from it (a glyph that drifted far inside its frame is a defect too).
        gap_left = island[0] - time["rect"][1]
        gap_right = battery["rect"][0] - island[1]
        ink_left = island[0] - time["ink"][1]
        ink_right = battery["ink"][0] - island[1]
        gap = self.tokens["flankGap"]
        for side, value, ink in (("left", gap_left, ink_left), ("right", gap_right, ink_right)):
            if abs(value - gap) > 0.5:
                rule.fail(snap, f"{side} frame gap to the island {fmt(value)} pt, want {fmt(gap)}")
            if not 0 <= ink - value <= 3:
                rule.fail(snap, f"{side} ink sits {fmt(ink - value)} pt inside its frame, want 0..3")
        if abs(gap_left - gap_right) > 1:
            rule.fail(snap, f"frame gaps differ: left {fmt(gap_left)} pt, right {fmt(gap_right)} pt")
        centre = (time["ink"][2] + time["ink"][3]) / 2
        if abs(centre - snap.band / 2) > 0.5:
            rule.fail(snap, f"time caps centre {fmt(centre)} pt, band centre {fmt(snap.band / 2)} pt")

    # L8 ----------------------------------------------------------------------------------
    def rule_l8(self, snap):
        if snap.state not in ("activity", "peek"):
            return
        island = snap.island()
        if island is None:
            return
        inset = self.tokens["islandInset"]
        rule = self.rules["L8"]
        checks = []
        lead = self.probe(snap, "wing.leading")
        trail = self.probe(snap, "wing.trailing") or self.probe(snap, "wing.glyph")
        # A wing's content is `islandInset` from the island side by its frame; its ink may sit
        # inside the frame (a glyph's side bearing, the dim bars of a paused visualizer) but never
        # outside it.
        if lead:
            checks.append((lead["id"], lead["rect"][0] - island[0], "left inset", inset))
        if trail:
            checks.append((trail["id"], island[1] - trail["rect"][1], "right inset", inset))
            checks.append((trail["id"], trail["rect"][1] - trail["ink"][1], "ink inside its frame", None))
        art = self.probe(snap, "peek.art")
        if art:
            checks.append(("peek.art", art["ink"][0] - island[0], "left inset", inset))
            checks.append(("peek.art", island[3] - art["ink"][3], "bottom inset", inset))
        if art:
            checks.append(("peek.art", art["rect"][2] - snap.band, "top inset below the band", self.tokens["header"]))
        for pid in ("peek.title", "peek.subtitle"):
            text = self.probe(snap, pid)
            if text:
                checks.append((pid, island[1] - text["ink"][1], "right inset (at least)", None))
        for wing in (lead, trail):
            if wing:
                centre = (wing["ink"][2] + wing["ink"][3]) / 2
                checks.append((wing["id"], centre - snap.band / 2, "centre off the band centre", 0.0))
        if not checks:
            return
        rule.inspect(snap)
        for pid, value, label, want in checks:
            rule.measure()
            if want is None:
                least = 0 if label.startswith("ink") else inset
                if value < least - 1:
                    rule.fail(snap, f"{pid} {label} {fmt(value)} pt, want at least {fmt(least)}")
            elif abs(value - want) > 1:
                rule.fail(snap, f"{pid} {label} {fmt(value)} pt, want {fmt(want)}")

    # L9 ----------------------------------------------------------------------------------
    def rule_l9(self, snap):
        if not self.expanded(snap) or self.probe(snap, "cmd.answer") is None:
            return
        rule = self.rules["L9"]
        badge, icon = self.probe(snap, "cmd.badge"), self.probe(snap, "cmd.fieldIcon")
        answer, text = self.probe(snap, "cmd.answer"), self.probe(snap, "cmd.fieldText")
        rule.inspect(snap)
        if badge and icon:
            rule.measure()
            d = (badge["ink"][0] + badge["ink"][1]) / 2 - (icon["ink"][0] + icon["ink"][1]) / 2
            if abs(d) > 1:
                rule.fail(snap, f"badge centre {d:+.1f} pt from the field icon centre, want within 1")
        if answer and text:
            rule.measure()
            d = answer["ink"][0] - text["ink"][0]
            if abs(d) > 1:
                rule.fail(snap, f"answer text starts {d:+.1f} pt from the field text, want within 1")
        actions = self.probe(snap, "cmd.actions")
        if actions and badge:
            rule.measure(2)
            height = actions["ink"][3] - actions["ink"][2]
            if height > 16:
                rule.fail(snap, f"Copy and Stop are {fmt(height)} pt tall together: stacked, want one row")
            d = (actions["ink"][2] + actions["ink"][3]) / 2 - (badge["ink"][2] + badge["ink"][3]) / 2
            if abs(d) > 1.5:
                rule.fail(snap, f"actions centre {d:+.1f} pt from the badge centre, want one line")

    # L10 ---------------------------------------------------------------------------------
    def rule_l10(self, snap):
        art, title = self.probe(snap, "np.art"), self.probe(snap, "np.title")
        bar, controls = self.probe(snap, "np.bar"), self.probe(snap, "np.controls")
        if not (self.expanded(snap) and art and title and bar and controls):
            return
        rule = self.rules["L10"]
        rule.inspect(snap)
        for label, value, want in (
            ("art to title column", title["rect"][0] - art["rect"][1], self.tokens["group"]),
            ("scrubber labels to transport row", controls["rect"][2] - bar["rect"][3], self.tokens["header"]),
        ):
            rule.measure()
            if abs(value - want) > 1:
                rule.fail(snap, f"{label} {fmt(value)} pt, want {fmt(want)}")


def main():
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    directory = Path(sys.argv[1])
    checker = Checker(directory)
    out = [f"layout gate: tokens from {checker.origin}",
           f"sidecars found: {checker.all_count}, settled and not skipped: {len(checker.snaps)}"]
    if not checker.snaps:
        out.append("FAIL: inspected 0 snapshots, the directory holds no settled sidecars")
        print("\n".join(out))
        return 1
    checker.run()
    for rule in checker.rules.values():
        rule.report(out)
    failed = [r.name for r in checker.rules.values() if r.broken]
    out.append(("FAIL: " + ", ".join(failed)) if failed else "layout gate OK")
    print("\n".join(out))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
