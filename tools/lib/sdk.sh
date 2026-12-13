#!/bin/bash
# Source this file: it sets SDK to the SDK the local tools compile against.
#
# Why a picker: the CLT macOS 27 SDKs declare SwiftUI's @State as a macro whose
# plugin (SwiftUIMacros) ships only with Xcode, so with Command Line Tools alone
# every file using @State fails. The newest SDK that compiles a tiny @State
# probe is used instead. GHNOTCH_SDK=<path> overrides; the choice is cached in
# build/.sdk (delete it to re-probe).
_sdk_probe() {
  local dir; dir="$(mktemp -d)"
  printf 'import SwiftUI\nstruct Probe: View {\n    @State private var on = false\n    var body: some View { Toggle("x", isOn: $on) }\n}\n' > "$dir/p.swift"
  xcrun swiftc -typecheck -sdk "$1" -target arm64-apple-macos14.0 -parse-as-library "$dir/p.swift" >/dev/null 2>&1
  local rc=$?
  rm -rf "$dir"
  return $rc
}

_sdk_pick() {
  if [ -n "${GHNOTCH_SDK:-}" ]; then
    echo "$GHNOTCH_SDK"
    return 0
  fi
  local cache="build/.sdk"
  if [ -f "$cache" ] && [ -d "$(cat "$cache")" ]; then
    cat "$cache"
    return 0
  fi
  local candidate
  # Real directories only (skip the MacOSX.sdk / MacOSX26.sdk symlinks), newest first.
  while IFS= read -r candidate; do
    if _sdk_probe "$candidate"; then
      mkdir -p build
      echo "$candidate" > "$cache"
      echo "$candidate"
      return 0
    fi
  done < <(find /Library/Developer/CommandLineTools/SDKs -maxdepth 1 -name 'MacOSX*.sdk' -type d | sort -rV)
  echo "no CLT SDK compiles @State; set GHNOTCH_SDK" >&2
  return 1
}

SDK="$(_sdk_pick)" || exit 1
echo "sdk: $SDK" >&2
