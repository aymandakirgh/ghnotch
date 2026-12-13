#!/bin/bash
# Visual gate: build, play the demo (full run plus held steps), snapshot the panel's own views
# and run the pixel checks in tools/visual-check.py over them. Needs a real display (the app
# has to render). Exits non-zero on any miss. Usage: tools/visual-gate.sh [outdir]
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="${1:-build/snapshots}"
LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT
if ! tools/snapshot.sh "$OUT" >"$LOG" 2>&1; then
  tail -20 "$LOG" >&2
  echo "FAIL: snapshot run failed" >&2
  exit 1
fi
tail -1 "$LOG"
# -I: ignore PYTHON* env and the cwd on sys.path.
python3 -I tools/visual-check.py "$OUT"
