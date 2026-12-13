#!/bin/bash
# End-to-end check of the DEBUG motion log: builds the app, runs it with
# `--demo` and GHNOTCH_MOTION_LOG set, then asserts the log has shape frames and
# every expected demo event. Usage: tools/motion-log-selftest.sh
# MIN_FRAMES (default 40) lowers/raises the frame floor. The current morph is
# mostly pop-in/out, so only "open" produces a run of frames (~30 each).
set -euo pipefail
cd "$(dirname "$0")/.."

MIN_FRAMES="${MIN_FRAMES:-40}"
TIMEOUT=30
EXPECTED="demo_start hover_in hover_out open press release pointer_in pointer_out close widen retract demo_end"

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

LOG="$(mktemp -t ghnotch-motion).jsonl"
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

[ -s "$LOG" ] || { echo "FAIL: motion log missing or empty ($LOG)" >&2; exit 1; }

FRAMES="$(grep -c '"ch":"shape"' "$LOG" || true)"
if [ "$FRAMES" -lt "$MIN_FRAMES" ]; then
  echo "FAIL: only $FRAMES shape frames (need >= $MIN_FRAMES)" >&2
  exit 1
fi

SUMMARY=""
for name in $EXPECTED; do
  n="$(grep -c "\"ev\":\"$name\"" "$LOG" || true)"
  if [ "$n" -lt 1 ]; then
    echo "FAIL: event '$name' missing from the log" >&2
    exit 1
  fi
  SUMMARY="$SUMMARY $name=$n"
done

echo "motion-log selftest OK: $FRAMES shape frames, events:$SUMMARY"
