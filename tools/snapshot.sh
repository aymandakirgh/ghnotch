#!/bin/bash
# Builds the app and runs the scripted demo with --snapshot: the panel renders its own
# views to PNG (no Screen Recording needed), one file per demo step plus mid-animation
# frames after `open` and `widen`. Usage: tools/snapshot.sh [outdir]  (default build/snapshots)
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

COUNT=$(find "$OUT" -name '*.png' | wc -l | tr -d ' ')
[ "$COUNT" -gt 0 ] || { echo "FAIL: no snapshots written to $OUT" >&2; exit 1; }
ls -1 "$OUT"
echo "snapshots: $COUNT in $OUT"
