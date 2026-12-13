#!/bin/bash
# Builds ThirdParty/mediaremote-adapter into build/adapter/ with cmake:
#   build/adapter/MediaRemoteAdapter.framework  (universal, ad-hoc signed by cmake)
#   build/adapter/mediaremote-adapter.pl
# Degrades instead of failing: without cmake it prints "skipped" and exits 0, and the
# app falls back to the AppleScript source at runtime. Usage: tools/build-adapter.sh
set -euo pipefail
cd "$(dirname "$0")/.."

SRC="ThirdParty/mediaremote-adapter"
OUT="build/adapter"
CMAKE_BUILD="build/adapter-cmake"

if ! command -v cmake >/dev/null 2>&1; then
  for candidate in /opt/homebrew/bin/cmake /usr/local/bin/cmake; do
    if [ -x "$candidate" ]; then PATH="$(dirname "$candidate"):$PATH"; break; fi
  done
fi
if ! command -v cmake >/dev/null 2>&1; then
  echo "build-adapter: skipped (cmake not found; brew install cmake). The app will use the AppleScript fallback."
  exit 0
fi

rm -rf "$OUT" "$CMAKE_BUILD"
mkdir -p "$OUT"
cmake -S "$SRC" -B "$CMAKE_BUILD" -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$CMAKE_BUILD" --target MediaRemoteAdapter >/dev/null

FRAMEWORK="$(find "$CMAKE_BUILD" -maxdepth 2 -name MediaRemoteAdapter.framework -type d | head -n 1)"
if [ -z "$FRAMEWORK" ]; then
  echo "build-adapter: cmake finished but MediaRemoteAdapter.framework was not produced" >&2
  exit 1
fi
# ditto keeps the framework's symlinks (Versions/Current) intact.
ditto "$FRAMEWORK" "$OUT/MediaRemoteAdapter.framework"
cp "$SRC/bin/mediaremote-adapter.pl" "$OUT/mediaremote-adapter.pl"
codesign --verify "$OUT/MediaRemoteAdapter.framework"
echo "build-adapter: built $OUT/MediaRemoteAdapter.framework"
