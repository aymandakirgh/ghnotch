#!/bin/bash
# Type-checks gh-notchTests/**/*.swift against the app sources and the XCTest
# stub in tools/xctest-stub (CLT ships no XCTest). Catches test compile errors
# before CI; it does not run anything. Usage: tools/typecheck-tests.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# shellcheck source=lib/sdk.sh
source tools/lib/sdk.sh
TARGET="arm64-apple-macos14.0"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/mods"
tools/mirror-sources.sh "$TMP/src"

# 1. XCTest stub module.
xcrun swiftc -emit-module -module-name XCTest -parse-as-library -sdk "$SDK" -target "$TARGET" \
  -emit-module-path "$TMP/mods/XCTest.swiftmodule" tools/xctest-stub/XCTest.swift

# 2. App module with testing enabled so `@testable import gh_notch` resolves.
# shellcheck disable=SC2046
(cd "$TMP/src" && xcrun swiftc -emit-module -enable-testing -module-name gh_notch -parse-as-library \
  -swift-version 5 -sdk "$SDK" -target "$TARGET" -Onone \
  -emit-module-path "$TMP/mods/gh_notch.swiftmodule" \
  $(find gh-notch -name '*.swift' | sort)) 2>&1 | grep -E "error:" && exit 1

# 3. The tests.
# shellcheck disable=SC2046
xcrun swiftc -typecheck -swift-version 5 -sdk "$SDK" -target "$TARGET" -I "$TMP/mods" \
  $(find gh-notchTests -name '*.swift' | sort)

echo "typecheck-tests OK ($(find gh-notchTests -name '*.swift' | wc -l | tr -d ' ') files)"
