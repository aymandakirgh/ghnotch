#!/usr/bin/env python3
"""Proof that the reel is smooth. Usage: check-reel-smooth.py <demo.mp4> <reel.json> [motion.jsonl [MotionTuning.swift]]

reel.json carries `events` (scripted steps, already in video seconds: capture time x time scale).
After each step the island moves, then settles. The script decodes the mp4 and takes the motion
span: from the step to the last frame within WINDOW seconds that changed by at least MOVING pixels.
Inside that span it counts runs of identical consecutive frames and reports the unique-frame rate.
It fails when a run is longer than MAX_RUN or the rate drops under MIN_RATE.

With a motion log (GHNOTCH_MOTION_LOG from the same reel run) it also measures the reel's
`reel_expand` open spring after dividing the log's clock by the time scale, and applies
motion-gate's own check (bounds from MotionTuning.swift, +-10 %), so a time scale that
distorted the curve shape would fail here.
"""
import importlib.util
import json
import subprocess
import sys

import numpy as np

WINDOW = 0.60        # seconds of video after a step in which the island can be moving
MAX_RUN = 2          # identical consecutive frames tolerated
MIN_RATE = 50.0      # unique frames per second during animation
SAME = 2             # a frame that changes at most this many pixels (by more than PIXEL) repeats the last
MOVING = 300         # changed pixels from which a frame still counts as motion (not a settled flicker)
PIXEL = 6            # grey levels a pixel must change by to count as changed (h264 noise stays under)
WIDTH, FPS = 640, 60
STEPS = ("reel_hover_peek", "reel_expand", "reel_pointer_leaves", "reel_peek_end", "reel_music",
         "reel_track_change", "reel_expand_music", "reel_collapse")


def decode(path):
    probe = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
         "-of", "csv=p=0", path], capture_output=True, text=True, check=True).stdout.strip().split(",")
    width, height = int(probe[0]), int(probe[1])
    out_h = int(round(height * WIDTH / width / 2) * 2)
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-vf", f"scale={WIDTH}:{out_h}:flags=area,format=gray",
         "-f", "rawvideo", "-"], capture_output=True, check=True).stdout
    frames = np.frombuffer(raw, dtype=np.uint8).reshape(-1, out_h, WIDTH).astype(np.int16)
    return frames


def open_spring(log_path, tuning, info):
    spec = importlib.util.spec_from_file_location("motion_gate", __file__.replace("check-reel-smooth", "motion-gate"))
    gate = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(gate)
    scale = info["timeScale"]
    events, frames = gate.load_log(log_path)
    t0 = events[0][0]

    def rescale(t):
        return (t - t0) * scale

    events = [(rescale(t), name) for t, name in events]
    frames = {ch: [(rescale(t), v) for t, v in rows] for ch, rows in frames.items()}
    names = [n for _, n in events]
    index = names.index("reel_expand")
    start, end = events[index][0], events[index + 1][0]
    row = gate.check_shape("reel_expand", "open", start, end, frames, gate.load_targets(tuning))
    return row


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    video, info = sys.argv[1], json.load(open(sys.argv[2], encoding="utf-8"))
    frames = decode(video)
    changed = (np.abs(frames[1:] - frames[:-1]) > PIXEL).sum(axis=(1, 2))
    same = changed <= SAME  # same[i]: frame i+1 repeats frame i
    failed = False
    print(f"{len(frames)} frames, {len(frames) / FPS:.1f} s, time scale {info['timeScale']}")
    for event in info["events"]:
        if event["name"] not in STEPS:
            continue
        first = int(round(event["t"] * FPS))
        last = min(len(frames) - 1, first + int(round(WINDOW * FPS)))
        moving = np.flatnonzero(changed[first:last] >= MOVING)
        window = same[first:first + int(moving[-1]) + 1] if len(moving) else same[first:first]
        run = longest = 0
        for repeated in window:
            run = run + 1 if repeated else 0
            longest = max(longest, run)
        # A frame is unique when it differs from the one before it.
        rate = (len(window) - int(window.sum())) / (len(window) / FPS) if len(window) else 0.0
        ok = longest <= MAX_RUN and rate >= MIN_RATE
        failed |= not ok
        print(f"  {event['name']:<20} t={event['t']:6.2f}s  longest identical run {longest}  "
              f"unique {rate:5.1f} fps  {'ok' if ok else 'FAIL'}")
    if len(sys.argv) > 3:
        tuning = sys.argv[4] if len(sys.argv) > 4 else "gh-notch/Notch/MotionTuning.swift"
        row = open_spring(sys.argv[3], tuning, info)
        print(f"  reel open spring: {row['cells']} {'ok' if row['ok'] else 'FAIL ' + row['note']}")
        failed |= not row["ok"]
    print("FAIL" if failed else "PASS")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
