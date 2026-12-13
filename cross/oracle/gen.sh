#!/bin/bash
# Compiles the pure Swift sources with Oracle.swift and writes cross/fixtures/*.json.
#   oracle/gen.sh           regenerate cross/fixtures in place
#   oracle/gen.sh --check   regenerate into a temp dir and diff against fixtures/; exit 1 on drift
# ORACLE_SRC=<dir> reads the Swift files from one flat directory instead of gh-notch/ (selftest.sh
# uses it to feed mutated copies). macOS only: it needs swiftc and the pinned SDK (tools/lib/sdk.sh).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CROSS="$(dirname "$HERE")"
ROOT="$(dirname "$CROSS")"

mode=write
case "${1:-}" in
  "") ;;
  --check) mode=check ;;
  *) echo "usage: oracle/gen.sh [--check]" >&2; exit 64 ;;
esac

if [ "$(uname -s)" != "Darwin" ]; then
  echo "oracle/gen.sh runs on macOS only (swiftc + Apple SDK)" >&2
  exit 2
fi

# sdk.sh caches its choice in ./build/.sdk, so source it from the repo root.
SDK="$(cd "$ROOT" && . tools/lib/sdk.sh 2>/dev/null && echo "$SDK")" || {
  echo "no usable macOS SDK (see tools/lib/sdk.sh, GHNOTCH_SDK)" >&2; exit 2; }

FILES="
Features/CommandBar/ArithmeticEvaluator.swift
Features/CommandBar/CommandParser.swift
Features/CommandBar/SSEParser.swift
Features/CommandBar/ChatStreamDecoder.swift
Features/CommandBar/CommandHistory.swift
Notch/NotchStateMachine.swift
Notch/NotchState.swift
Notch/NotchEvent.swift
Features/NowPlaying/NowPlayingLogic.swift
Features/NowPlaying/NowPlayingState.swift
Features/Battery/BatterySnapshot.swift
Notch/MotionTuning.swift
"

sources=()
for rel in $FILES; do
  if [ -n "${ORACLE_SRC:-}" ]; then
    f="$ORACLE_SRC/$(basename "$rel")"
  else
    f="$ROOT/gh-notch/$rel"
  fi
  [ -f "$f" ] || { echo "missing Swift source: $f" >&2; exit 2; }
  sources+=("$f")
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

xcrun swiftc -parse-as-library -O -sdk "$SDK" -target "$(uname -m)-apple-macos14.0" \
  -o "$TMP/oracle" "$HERE/Oracle.swift" "${sources[@]}"

if [ "$mode" = check ]; then
  mkdir "$TMP/out"
  "$TMP/oracle" "$HERE/inputs" "$TMP/out"
  if ! diff -ru "$CROSS/fixtures" "$TMP/out" > "$TMP/drift.diff"; then
    head -n 40 "$TMP/drift.diff" >&2
    echo "oracle: fixtures drifted from the Swift sources; run oracle/gen.sh and review the diff" >&2
    exit 1
  fi
  echo "oracle: $(ls "$TMP/out" | wc -l | tr -d ' ') fixtures match Swift" >&2
else
  mkdir -p "$CROSS/fixtures" "$TMP/out"
  "$TMP/oracle" "$HERE/inputs" "$TMP/out"
  # Replace the set, so a removed fixture does not linger.
  rm -f "$CROSS"/fixtures/*.json
  cp "$TMP"/out/*.json "$CROSS/fixtures/"
  echo "oracle: wrote $(ls "$CROSS"/fixtures/*.json | wc -l | tr -d ' ') fixtures" >&2
fi
