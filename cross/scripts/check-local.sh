#!/usr/bin/env bash
# Every local gate, in order. Gates for later slices (tokens, oracle) are added by their slices.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=env.sh
source scripts/env.sh

pnpm install --frozen-lockfile
pnpm typecheck
pnpm test
cargo test --manifest-path src-tauri/Cargo.toml --workspace
GHN_CROSS_CHECK=1 cargo check --manifest-path src-tauri/Cargo.toml --workspace --target x86_64-pc-windows-msvc
cargo check --manifest-path src-tauri/Cargo.toml -p ghn-core -p ghn-linux --target x86_64-unknown-linux-gnu
echo "check-local: all gates passed"
