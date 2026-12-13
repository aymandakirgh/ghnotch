#!/bin/bash
# Fails on a literal padding, stack spacing, font size, line spacing or tracking in the views.
# Those numbers live in gh-notch/Notch/NotchSpacing.swift and NotchType.swift; a view names the
# role (`NotchSpacing.section`, `.notchType(.callout)`), never the number. `spacing: 0` and a
# bare `.padding()` are not literals. Frame sizes of a view's own parts stay in the view.
# Skipped on purpose: Settings (a system Form with its own fixed size), Debug, and the two token
# files themselves. Prints how many files it inspected; zero fails, a gate over nothing passes
# anything. Usage: tools/no-layout-literals.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# Notch/ holds the root views and layout; Features views are *View*.swift plus the view helpers
# whose names do not say so.
FILES=$( { find gh-notch/Notch -name '*.swift'
           find gh-notch/Features -name '*View*.swift'
           echo gh-notch/Features/NowPlaying/MarqueeText.swift
           echo gh-notch/Features/NowPlaying/NowPlayingVisuals.swift
         } | grep -vE 'Notch(Spacing|Type)\.swift$' | sort -u )
COUNT=$(echo "$FILES" | grep -c . || true)
if [ "$COUNT" -eq 0 ]; then
  echo "FAIL: inspected 0 files" >&2
  exit 1
fi

PATTERN='\.padding\((\.[a-zA-Z]+, *)?-?[0-9]|spacing: *-?[1-9]|\.system\(size: *[0-9]|\.lineSpacing\(-?[0-9]|\.tracking\(-?[0-9]|\.kerning\(-?[0-9]|EdgeInsets\([^)]*[0-9]'
FOUND=0
while IFS= read -r file; do
  [ -f "$file" ] || { echo "FAIL: $file is listed but missing" >&2; exit 1; }
  HITS=$(grep -nE "$PATTERN" "$file" | grep -vE '^[0-9]+:[[:space:]]*//' || true)
  if [ -n "$HITS" ]; then
    echo "$HITS" | sed "s|^|$file:|"
    FOUND=$((FOUND + $(echo "$HITS" | grep -c .)))
  fi
done <<< "$FILES"

echo "no-layout-literals: inspected $COUNT files, $FOUND literals"
[ "$FOUND" -eq 0 ]
