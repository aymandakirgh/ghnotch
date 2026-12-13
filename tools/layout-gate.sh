#!/bin/bash
# Layout gate: measure spacing on the held snapshots against the tokens. Without an argument it
# builds and snapshots first (tools/snapshot.sh), the same snapshots tools/visual-gate.sh reads.
# Needs a real display. Exit code is the checker's. Usage: tools/layout-gate.sh [snapshot-dir]
set -euo pipefail
cd "$(dirname "$0")/.."

if [ $# -ge 1 ]; then
  DIR="$1"
else
  DIR="build/snapshots"
  LOG="$(mktemp)"
  trap 'rm -f "$LOG"' EXIT
  if ! tools/snapshot.sh "$DIR" >"$LOG" 2>&1; then
    tail -20 "$LOG" >&2
    echo "FAIL: snapshot run failed" >&2
    exit 1
  fi
fi
# -I: ignore PYTHON* env and the cwd on sys.path (the checker adds tools/lib itself).
python3 -I tools/layout-check.py "$DIR"
