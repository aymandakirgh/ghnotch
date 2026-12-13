#!/bin/bash
# Proves gen.sh --check can fail: it feeds the generator copies of the Swift sources, first
# untouched (must pass), then with one mutation each in MotionTuning.swift and CommandParser.swift
# (must exit 1). A checker that has never been seen to fail proves nothing.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$(dirname "$HERE")")"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fresh_copy() {
  rm -rf "$TMP/src"; mkdir "$TMP/src"
  for rel in Features/CommandBar/{ArithmeticEvaluator,CommandParser,SSEParser,ChatStreamDecoder,CommandHistory} \
             Notch/{NotchStateMachine,NotchState,NotchEvent,MotionTuning} \
             Features/NowPlaying/{NowPlayingLogic,NowPlayingState} Features/Battery/BatterySnapshot; do
    cp "$ROOT/gh-notch/$rel.swift" "$TMP/src/"
  done
}

# run_gen <label> <expected exit code>
run_gen() {
  local rc=0
  ORACLE_SRC="$TMP/src" "$HERE/gen.sh" --check >"$TMP/log" 2>&1 || rc=$?
  if [ "$rc" -ne "$2" ]; then
    echo "selftest FAIL: $1: gen.sh --check exited $rc, expected $2" >&2
    tail -n 15 "$TMP/log" >&2
    exit 1
  fi
  echo "selftest ok: $1 (exit $rc)"
}

# mutate <file> <old> <new>: exact single replacement, and the copy must actually change.
mutate() {
  local file="$TMP/src/$1"
  python3 -I - "$file" "$2" "$3" <<'PY'
import sys
path, old, new = sys.argv[1:4]
text = open(path, encoding="utf-8").read()
if text.count(old) != 1:
    sys.exit("selftest: %r found %d times in %s, expected 1" % (old, text.count(old), path))
open(path, "w", encoding="utf-8").write(text.replace(old, new))
PY
}

fresh_copy
run_gen "unmutated copy matches the committed fixtures" 0

fresh_copy
mutate MotionTuning.swift 'case .open: return SpringSpec(response: 0.38, dampingFraction: 0.66)' \
                          'case .open: return SpringSpec(response: 0.39, dampingFraction: 0.66)'
run_gen "MotionTuning mutation (open response 0.38 -> 0.39) is caught" 1

fresh_copy
mutate CommandParser.swift 'String(rest.reversed())' 'String(rest)'
run_gen "CommandParser mutation (reverse stops reversing) is caught" 1

fresh_copy
mutate CommandParser.swift 'formatter.maximumFractionDigits = 6' 'formatter.maximumFractionDigits = 5'
run_gen "CommandParser mutation (6 -> 5 fraction digits) is caught" 1

echo "selftest: all checks behaved"
