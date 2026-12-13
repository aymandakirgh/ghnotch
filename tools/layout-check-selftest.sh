#!/bin/bash
# Proves tools/layout-check.py can pass and can fail: synthetic sidecars, no app needed.
# Usage: tools/layout-check-selftest.sh
set -euo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
python3 -I tools/layout-check-selftest.py "$TMP"
