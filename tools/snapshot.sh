#!/bin/bash
# Builds the app and runs the scripted demo with --snapshot: the panel renders its own
# views to PNG (no Screen Recording needed), one file per demo step plus mid-animation
# frames after `open` and `widen`. Then, for the steps whose settled look matters, one run per
# step with `--demo-hold`, captured again at 1.5 s and 3 s into <outdir>/held/<step>/ (these are
# the snapshots to judge layout and contrast on). Usage: tools/snapshot.sh [outdir]
# (default build/snapshots)
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="${1:-build/snapshots}"
tools/build-local.sh
rm -rf "$OUT"
mkdir -p "$OUT"

build/gh-notch.app/Contents/MacOS/gh-notch --demo --snapshot "$OUT" >/dev/null 2>&1 &
PID=$!
for _ in $(seq 1 120); do
  kill -0 "$PID" 2>/dev/null || break
  sleep 1
done
if kill -0 "$PID" 2>/dev/null; then
  kill "$PID" 2>/dev/null || true
  echo "FAIL: demo did not exit within 120 s" >&2
  exit 1
fi

# Steps held on screen: collapsed again after music (retract), the open island, the
# track-change peek, music playing (np_start) and paused (np_pause) with the flanks beside the island,
# the panel opened over music, and the AI bar's thinking, streaming, island orb and answer peek (the ai_* holds also capture a frame at 1.9 s, 400 ms after the 1.5 s one).
HOLD_STEPS="retract open np_start np_track np_pause np_open ai_thinking ai_streaming ai_orb ai_peek"
for STEP in $HOLD_STEPS; do
  HOLD_OUT="$OUT/held/$STEP"
  mkdir -p "$HOLD_OUT"
  build/gh-notch.app/Contents/MacOS/gh-notch --demo-hold "$STEP" --snapshot "$HOLD_OUT" >/dev/null 2>&1 &
  PID=$!
  FOUND=""
  # The last held capture lands about 3 s after the step; its sidecar is written last.
  for _ in $(seq 1 90); do
    if compgen -G "$HOLD_OUT/*_${STEP}_3[0-9][0-9][0-9].json" >/dev/null; then FOUND=1; break; fi
    kill -0 "$PID" 2>/dev/null || break
    sleep 1
  done
  sleep 0.5
  kill "$PID" 2>/dev/null || true
  wait "$PID" 2>/dev/null || true
  [ -n "$FOUND" ] || { echo "FAIL: hold $STEP produced no settled snapshot" >&2; exit 1; }
done

COUNT=$(find "$OUT" -name '*.png' | wc -l | tr -d ' ')
[ "$COUNT" -gt 0 ] || { echo "FAIL: no snapshots written to $OUT" >&2; exit 1; }
ls -1 "$OUT"/*.png
echo "snapshots: $COUNT in $OUT"
