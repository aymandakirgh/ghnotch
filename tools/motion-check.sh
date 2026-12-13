#!/bin/bash
# Compiles tools/motion-check.swift with the pure gh-notch/Notch/MotionTuning.swift and
# runs it: simulates every spring role on a unit step and exits non-zero when one misses
# the PROGRESS.md targets table. Usage: tools/motion-check.sh
set -euo pipefail
cd "$(dirname "$0")/.."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

xcrun swiftc -parse-as-library -O -o "$TMP/motion-check" \
  tools/motion-check.swift gh-notch/Notch/MotionTuning.swift
"$TMP/motion-check"
