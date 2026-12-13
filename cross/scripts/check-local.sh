#!/usr/bin/env bash
# Every local gate, in order. No pipes anywhere: a pipe would hide a failing exit code.
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=env.sh
source scripts/env.sh

manifest=src-tauri/Cargo.toml

step() { printf '\n== %s\n' "$*"; }

step "pnpm install"
pnpm install --frozen-lockfile
step "pnpm typecheck"
pnpm typecheck
step "pnpm test"
pnpm test
step "pnpm build"
pnpm build
step "design tokens match the Swift sources"
node scripts/gen-tokens.ts --check

# The oracle compiles the Swift sources, so it only runs where swiftc exists (the Mac).
if command -v swiftc >/dev/null 2>&1; then
  step "oracle fixtures match the Swift sources"
  oracle/gen.sh --check
  step "oracle self-test (a mutated source must fail the check)"
  oracle/selftest.sh
else
  step "oracle: skipped, swiftc not found"
fi

step "cargo test --workspace"
cargo test --manifest-path "$manifest" --workspace
# build.rs skips tauri_build for a Windows target on a non-Windows host when this is set.
# No default features: the ring TLS provider compiles C, and this Mac has no Windows C headers.
step "cargo check, Windows target"
GHN_CROSS_CHECK=1 cargo check --manifest-path "$manifest" --workspace --no-default-features --target x86_64-pc-windows-msvc
# The app crate needs GTK headers, so only the crates that compile without them are checked.
step "cargo check, Linux target (ghn-core, ghn-linux)"
cargo check --manifest-path "$manifest" -p ghn-core -p ghn-linux --target x86_64-unknown-linux-gnu

printf '\ncheck-local: all gates passed\n'
