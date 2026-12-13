#!/usr/bin/env python3
"""Analyse a gh-notch DEBUG motion log (GHNOTCH_MOTION_LOG, JSONL) against the
PROGRESS.md targets table. Usage: motion-gate.py <log.jsonl> <report.md> [MotionTuning.swift]

The log is split at each `ev` mark (the --demo run). Per transition it measures the
overshoot (or undershoot) of the dominant dimension as a percentage of the step, the 2 %
band settle time, and, for `open`, the delay between the first shape movement and the first
content frame with opacity > 0.01. Bounds come from MotionTuning.swift (MotionTargets), so
the gate and motion-check.sh can never disagree about the table. Each bound gets a +-10 %
tolerance because the log is sampled at display frames, not integrated.
Exit status 0 when every checked transition meets its bounds, 1 otherwise.
"""
import json
import re
import sys

TOLERANCE = 0.10
BAND = 0.02
MIN_TWEEN_FRAMES = 4
FRAME_SLACK_MS = 25.0  # one display frame plus jitter, for "no delay" and similar checks

# demo event -> (role, channel). hover_in/hover_out are the compact island appearing and
# leaving, so they follow the open/close roles; pointer_*/press/release drive the scale.
SHAPE_EVENTS = {
    "hover_in": "open",
    "hover_out": "close",
    "open": "open",
    "close": "close",
    "widen": "widen",
    "retract": "retract",
    # Music: np_start widens the island, np_track grows it into the track-change peek,
    # np_peek_end is the peek ending (back to the activity), np_open/np_close open and close
    # the panel over the music, np_stop retracts. np_pause must not move the shape at all.
    "np_start": "widen",
    "np_track": "widen",
    "np_peek_end": "widen",
    "np_open": "open",
    "np_close": "close",
    "np_stop": "retract",
}
STILL_EVENTS = ("np_pause",)
SCALE_EVENTS = {
    "pointer_in": "hoverIn",
    "pointer_out": "hoverOut",
    "press": "press",
    "release": "press",
}
SCALE_FINAL = {"pointer_in": 1.06, "pointer_out": 1.0, "press": 0.95, "release": 1.0}
SCALE_FINAL_TOL = 0.006
CONTENT_DELAY = (40.0, 60.0)  # ms, MotionTargets.contentDelayRange
STAGE_BLUR = 10.0
STAGE_SCALE_X = 0.75


def load_targets(path):
    text = open(path, encoding="utf-8").read()
    pattern = re.compile(
        r"case \.(\w+): return RoleTarget\(overshootMin: ([\d.]+), overshootMax: ([\d.]+), "
        r"settleMax: ([\d.]+)\)"
    )
    targets = {m[0]: (float(m[1]), float(m[2]), float(m[3]) * 1000) for m in pattern.findall(text)}
    if not targets:
        sys.exit("motion-gate: no RoleTarget lines found in " + path)
    return targets


def load_log(path):
    events, frames = [], {}
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
            row = json.loads(line)
            if "ev" in row:
                events.append((row["t"], row["ev"]))
            else:
                frames.setdefault(row["ch"], []).append((row["t"], row["v"]))
    events.sort()
    return events, frames


def windows(events):
    """(name, start, end, occurrence index) for each demo step, end = next event."""
    seen = {}
    out = []
    for index, (start, name) in enumerate(events):
        if name in ("demo_start", "demo_end"):
            continue
        end = events[index + 1][0] if index + 1 < len(events) else start + 1.0
        seen[name] = seen.get(name, 0) + 1
        out.append((name, start, end, seen[name]))
    return out


def step_metrics(series, start, end):
    """series = [(t, value)]. Returns None when the window has no frames."""
    before = [v for t, v in series if t < start]
    inside = [(t, v) for t, v in series if start <= t < end]
    if not inside:
        return None
    rest = before[-1] if before else inside[0][1]
    final = inside[-1][1]
    delta = final - rest
    if abs(delta) < 1e-9:
        return {"rest": rest, "final": final, "delta": 0.0, "frames": len(inside)}
    sign = 1.0 if delta > 0 else -1.0
    over = max(0.0, max((v - final) * sign for _, v in inside)) / abs(delta) * 100
    band = BAND * abs(delta)
    outside = [t for t, v in inside if abs(v - final) > band]
    settle = (max(outside) - start) * 1000 if outside else 0.0
    tween = sum(1 for _, v in inside if 0.02 < (v - rest) / delta < 0.98)
    first_move = next((t for t, v in inside if abs(v - rest) > 0.002 * abs(delta)), None)
    return {
        "rest": rest, "final": final, "delta": delta, "overshoot": over,
        "settle": settle, "tween": tween, "frames": len(inside), "first_move": first_move,
    }


def shape_dimension(frames, start, end):
    """Pick width or height, whichever has the larger step in this window."""
    best = None
    for index, label in ((0, "width"), (1, "height")):
        series = [(t, v[index]) for t, v in frames.get("shape", [])]
        metrics = step_metrics(series, start, end)
        if metrics and (best is None or abs(metrics["delta"]) > abs(best[1]["delta"])):
            best = (label, metrics)
    return best


def within(value, low, high):
    return low * (1 - TOLERANCE) <= value <= high * (1 + TOLERANCE) or (low == 0 and value <= high * (1 + TOLERANCE))


def check_shape(name, role, start, end, frames, targets):
    low, high, settle_max = targets[role]
    found = shape_dimension(frames, start, end)
    if found is None or abs(found[1]["delta"]) < 1.0:
        return {"name": name, "ok": False, "role": role, "note": "no shape movement", "cells": ["-"] * 5}
    label, m = found
    problems = []
    if m["tween"] < MIN_TWEEN_FRAMES:
        problems.append(f"pop ({m['tween']} tween frames)")
    if not within(m["overshoot"], low, high):
        problems.append(f"overshoot {m['overshoot']:.1f}% outside {low:g}-{high:g}")
    if m["settle"] > settle_max * (1 + TOLERANCE):
        problems.append(f"settle {m['settle']:.0f}ms > {settle_max:g}")
    return {
        "name": name, "role": role, "ok": not problems, "note": "; ".join(problems),
        "settle": m["settle"], "overshoot": m["overshoot"], "start": m.get("first_move"),
        "cells": [label, f"{m['delta']:+.1f}", f"{m['overshoot']:.1f}", f"{m['settle']:.0f}", str(m["tween"])],
    }


def check_still(name, start, end, frames):
    """The shape must not move in this window (paused music keeps the island as it was)."""
    moved = 0.0
    for index in (0, 1):
        series = [(t, v[index]) for t, v in frames.get("shape", [])]
        # A shape that does not move is not redrawn, so an empty window is the pass case.
        inside = [v for t, v in series if start <= t < end]
        if inside:
            moved = max(moved, max(inside) - min(inside))
    ok = moved < 1.0
    return {
        "name": name, "role": "-", "ok": ok, "note": "" if ok else f"shape moved {moved:.1f}px while paused",
        "cells": ["-", f"{moved:.2f}", "-", "-", "-"],
    }


def check_scale(name, role, start, end, frames, targets):
    low, high, settle_max = targets[role]
    series = [(t, v[0]) for t, v in frames.get("scale", [])]
    m = step_metrics(series, start, end)
    if m is None or abs(m["delta"]) < 1e-4:
        return {"name": name, "ok": False, "role": role, "note": "no scale movement", "cells": ["-"] * 5}
    problems = []
    if abs(m["final"] - SCALE_FINAL[name]) > SCALE_FINAL_TOL:
        problems.append(f"final scale {m['final']:.3f}, want {SCALE_FINAL[name]}")
    if m["tween"] < MIN_TWEEN_FRAMES:
        problems.append(f"pop ({m['tween']} tween frames)")
    if not within(m["overshoot"], low, high):
        problems.append(f"overshoot {m['overshoot']:.1f}% outside {low:g}-{high:g}")
    if m["settle"] > settle_max * (1 + TOLERANCE):
        problems.append(f"settle {m['settle']:.0f}ms > {settle_max:g}")
    return {
        "name": name, "role": role, "ok": not problems, "note": "; ".join(problems),
        "cells": ["scale", f"{m['delta']:+.3f}", f"{m['overshoot']:.1f}", f"{m['settle']:.0f}", str(m["tween"])],
    }


def check_content(name, start, end, frames, shape_start):
    """Staging of the section content for one open or close window."""
    series = [(t, v) for t, v in frames.get("content", []) if start <= t < end]
    if not series or shape_start is None:
        return {"name": name, "ok": False, "note": "no content frames", "cells": ["-"] * 4}
    problems = []
    opening = name == "open"
    if opening:
        # SwiftUI evaluates the modifier once at rest when the view is created; the
        # insertion proper starts at the first hidden frame.
        hidden = next((i for i, (_, v) in enumerate(series) if v[0] <= 0.01), None)
        if hidden is None:
            return {"name": name, "ok": False, "note": "no hidden insertion frame", "cells": ["-"] * 4}
        series = series[hidden:]
    first_visible = next((t for t, v in series if v[0] > 0.01), None)
    changing = [t for (t, v), (_, prev) in zip(series[1:], series) if abs(v[0] - prev[0]) > 1e-4]
    if opening:
        delay = (first_visible - shape_start) * 1000 if first_visible is not None else None
        low, high = CONTENT_DELAY
        if delay is None or not (low * (1 - TOLERANCE) <= delay <= high * (1 + TOLERANCE)):
            problems.append(f"content delay {delay if delay is None else round(delay)}ms outside {low:g}-{high:g}")
        first, last = series[0][1], series[-1][1]
        if abs(first[1] - STAGE_BLUR) > 1.0 or abs(first[2] - STAGE_SCALE_X) > 0.03 or first[0] > 0.05:
            problems.append(f"insertion starts at {first}, want [0, {STAGE_BLUR:g}, {STAGE_SCALE_X}]")
        if last[0] < 0.98 or last[1] > 0.5 or last[2] < 0.98:
            problems.append(f"insertion ends at {last}, want [1, 0, 1]")
        cell = f"{delay:.0f} ms delay" if delay is not None else "none"
    else:
        lead = (changing[0] - shape_start) * 1000 if changing else None
        if lead is None or lead > FRAME_SLACK_MS:
            problems.append(f"removal starts {lead if lead is None else round(lead)}ms after the shell, want none")
        last = series[-1][1]
        if last[0] > 0.05 or abs(last[1] - STAGE_BLUR) > 1.5 or abs(last[2] - STAGE_SCALE_X) > 0.05:
            problems.append(f"removal ends at {last}, want [0, {STAGE_BLUR:g}, {STAGE_SCALE_X}]")
        cell = f"{lead:.0f} ms lead" if lead is not None else "none"
    return {
        "name": name, "ok": not problems, "note": "; ".join(problems),
        "cells": [cell, f"{series[0][1][0]:.2f}->{series[-1][1][0]:.2f}",
                  f"{series[0][1][1]:.1f}->{series[-1][1][1]:.1f}",
                  f"{series[0][1][2]:.2f}->{series[-1][1][2]:.2f}"],
    }


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    log_path, report_path = sys.argv[1], sys.argv[2]
    tuning = sys.argv[3] if len(sys.argv) > 3 else "gh-notch/Notch/MotionTuning.swift"
    targets = load_targets(tuning)
    events, frames = load_log(log_path)

    shape_rows, scale_rows, content_rows = [], [], []
    for name, start, end, occurrence in windows(events):
        if name in SHAPE_EVENTS:
            row = check_shape(name, SHAPE_EVENTS[name], start, end, frames, targets)
            row["occurrence"] = occurrence
            shape_rows.append(row)
            if name in ("open", "close"):
                content = check_content(name, start, end, frames, row.get("start"))
                content["occurrence"] = occurrence
                content_rows.append(content)
        elif name in STILL_EVENTS:
            row = check_still(name, start, end, frames)
            row["occurrence"] = occurrence
            shape_rows.append(row)
        elif name in SCALE_EVENTS:
            row = check_scale(name, SCALE_EVENTS[name], start, end, frames, targets)
            row["occurrence"] = occurrence
            scale_rows.append(row)

    expected = set(SHAPE_EVENTS) | set(SCALE_EVENTS) | set(STILL_EVENTS)
    missing = sorted(expected - {name for _, name in events})
    all_rows = shape_rows + scale_rows + content_rows
    ok = bool(all_rows) and not missing and all(r["ok"] for r in all_rows)

    lines = ["# Motion report", "", f"Log: `{log_path}`  ", f"Result: **{'PASS' if ok else 'FAIL'}** "
             f"(tolerance +-{TOLERANCE * 100:.0f} % on each bound, 2 % settle band)", ""]
    if missing:
        lines += [f"Missing demo events: {', '.join(missing)}", ""]

    def table(title, header, rows, with_role):
        lines.extend([f"## {title}", "", "| step | #" + (" | role" if with_role else "") + " | " + " | ".join(header)
                      + " | verdict |", "|" + "---|" * (len(header) + 3 + (1 if with_role else 0))])
        for r in rows:
            verdict = "ok" if r["ok"] else "MISS: " + r["note"]
            role = f" | {r['role']}" if with_role else ""
            lines.append(f"| {r['name']} | {r['occurrence']}{role} | " + " | ".join(r["cells"]) + f" | {verdict} |")
        lines.append("")

    table("Shape (dominant dimension, px)", ["dim", "step", "overshoot %", "settle ms", "tween frames"],
          shape_rows, True)
    table("Scale (hover, press)", ["channel", "step", "overshoot %", "settle ms", "tween frames"],
          scale_rows, True)
    table("Content stage", ["timing", "opacity", "blur", "scaleX"], content_rows, False)
    lines.append("Targets (from MotionTuning.swift): " + ", ".join(
        f"{k} {v[0]:g}-{v[1]:g} %, <= {v[2]:g} ms" for k, v in sorted(targets.items())))
    lines.append("")
    lines.append("Shadow fade (300 ms ease) has no log channel; it is a fixed `easeOut` in NotchMotion.")
    with open(report_path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")
    print("\n".join(lines))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
