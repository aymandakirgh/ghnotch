#!/bin/bash
# Builds the app, runs it with --demo and GHNOTCH_MOTION_LOG, waits for it to exit and
# analyses the log against the PROGRESS.md targets table (tools/motion-gate.py). Writes
# build/motion-report.md; exits non-zero on any miss. Needs a real display: the app has to
# render for the log to contain frames. Usage: tools/motion-gate.sh
set -euo pipefail
cd "$(dirname "$0")/.."

TIMEOUT=60
BUILD_LOG="$(mktemp)"
if ! tools/build-local.sh >"$BUILD_LOG" 2>&1; then
  grep -E "error" "$BUILD_LOG" >&2 || true
  rm -f "$BUILD_LOG"
  echo "FAIL: build-local.sh failed" >&2
  exit 1
fi
rm -f "$BUILD_LOG"

if pgrep -x gh-notch >/dev/null; then
  echo "warning: another gh-notch process is already running (pid $(pgrep -x gh-notch | tr '\n' ' ')); leaving it alone" >&2
fi

LOG="$(mktemp -t ghnotch-gate).jsonl"
trap 'rm -f "$LOG"' EXIT

GHNOTCH_MOTION_LOG="$LOG" build/gh-notch.app/Contents/MacOS/gh-notch --demo >/dev/null 2>&1 &
PID=$!
for ((i = 0; i < TIMEOUT; i++)); do
  kill -0 "$PID" 2>/dev/null || break
  sleep 1
done
if kill -0 "$PID" 2>/dev/null; then
  kill "$PID" 2>/dev/null || true
  wait "$PID" 2>/dev/null || true
  echo "FAIL: demo did not exit within ${TIMEOUT}s (killed pid $PID)" >&2
  exit 1
fi
wait "$PID" || { echo "FAIL: app exited non-zero" >&2; exit 1; }
[ -s "$LOG" ] || { echo "FAIL: motion log missing or empty" >&2; exit 1; }

mkdir -p build
# -I: ignore PYTHON* env and the cwd on sys.path.
python3 -I tools/motion-gate.py "$LOG" build/motion-report.md gh-notch/Notch/MotionTuning.swift
