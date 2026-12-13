#!/bin/bash
# Full-module type-check of the app sources against the CommandLineTools macOS SDK.
# Catches type errors locally without Xcode (XCTest targets still need CI: the CLT
# toolchain ships no XCTest module). #Preview blocks are stripped in a temp copy —
# the CLT toolchain has no PreviewsMacros plugin. Usage: tools/typecheck.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# shellcheck source=lib/sdk.sh
source tools/lib/sdk.sh
TARGET="arm64-apple-macos14.0"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

tools/mirror-sources.sh "$TMP"

cd "$TMP"
# shellcheck disable=SC2046
xcrun swiftc -typecheck \
  -sdk "$SDK" \
  -target "$TARGET" \
  -parse-as-library \
  $(find gh-notch -name '*.swift' | sort)

echo "typecheck OK ($(find gh-notch -name '*.swift' | wc -l | tr -d ' ') files)"
