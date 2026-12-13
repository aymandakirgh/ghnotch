#!/bin/bash
# Copies gh-notch/**/*.swift into <dest>/gh-notch/..., stripping top-level
# `#Preview {` ... `}` blocks (closing brace at column 0, the repo's preview
# convention): the CLT toolchain has no PreviewsMacros plugin.
# Usage: tools/mirror-sources.sh <dest-dir>   (run from anywhere)
set -euo pipefail
cd "$(dirname "$0")/.."
DEST="$1"
while IFS= read -r f; do
  mkdir -p "$DEST/$(dirname "$f")"
  awk '
    /^#Preview/ { skip = 1; next }
    skip && /^\}/ { skip = 0; next }
    !skip { print }
  ' "$f" > "$DEST/$f"
done < <(find gh-notch -name '*.swift' | sort)
