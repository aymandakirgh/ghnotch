# PROGRESS — gh-notch v0.5 "Kinetic" (GRO-508)

**Resume here:** M5
**Updated:** 2026-12-13 18:34
**Branch:** `v0.5-kinetic` (draft PR to `main` once M1 lands; CI runs on PRs)

Source of truth for this build. A fresh session reads THIS FILE and continues
from the first unchecked milestone. It never restarts from scratch, and never
re-derives the plan from the original prompt.

## Ground rules

- Clean-room per `docs/LICENSING-POLICY.md`: reuse observed behaviour only (durations,
  overshoot, staging). Spring constants below are our own tuning to those targets.
- This Mac has Command Line Tools only (no Xcode.app) but SwiftUI compiles with `swiftc`,
  so the app is built and run locally with `tools/build-local.sh`. XCTest stays CI-only.
- Test machine: Mac17,4, built-in notched Liquid Retina 2880x1864, macOS 27.2.1.
- Commits: conventional, `feat: GRO-508 — ...`. Never `git add -A`.
- Gates that wait for Ayman: the `v0.5.0` tag (public release), merging to `main`,
  the $99 Apple Developer account.

## Motion targets (measured behaviour, our own constants)

| Role | Target |
|---|---|
| open (collapsed → peek/expanded) | overshoot 4–8 % of the size step, settles (2 % band) ≤ 420 ms |
| close | overshoot ≤ 2 %, settles ≤ 260 ms, closes faster than it opens |
| hover in | scale ≈ 1.06, lively pulse (10–20 % of the step), shadow fades in over 300 ms |
| hover out | no visible bounce (< 5 % of the step) |
| press | scale ≈ 0.95, springs back |
| widen (activity appears) | overshoot ≤ 2 %, settles ≤ 340 ms |
| retract (activity leaves) | undershoot 4–8 %, settles ≤ 500 ms |
| content in | starts 40–60 ms after the shell; opacity 0→1, blur ≈ 10→0 pt, scaleX 0.75→1 |
| content out | reverse of content in, no delay |
| shape | width, height and all four corner radii on one spring, continuous corners |

## Milestones

- [x] **M1 — Local build + capture harness + manual DMG workflow**
  - Acceptance: `tools/typecheck.sh && tools/build-local.sh && test -x build/gh-notch.app/Contents/MacOS/gh-notch && tools/motion-log-selftest.sh`
  - Verify: same as acceptance
  - Notes: DONE locally, verified by the orchestrator (selftest: 57 shape frames, all events). SDK pinned to MacOSX26.5 by `tools/lib/sdk.sh` (27.x makes `@State` a macro needing Xcode). swiftlint needs `TOOLCHAIN_DIR=/Library/Developer/CommandLineTools`. The `release.yml` workflow_dispatch change sits on local branch `v0.5-release-dispatch` until the gh token has the `workflow` scope. Baseline of the OLD morph: close/hover/widen/retract have zero tween frames (pop), open moves height only with ~0 % overshoot. Draft PR #9.

- [x] **M2 — Motion engine (continuous-corner shape, role springs, staged content)**
  - Acceptance: `tools/typecheck.sh && tools/typecheck-tests.sh && tools/motion-check.sh && tools/motion-gate.sh && tools/ci-green.sh`
  - Verify: same as acceptance. motion-check proves the spring constants analytically; motion-gate measures the running build from the DEBUG motion log (screen recording waits on the permission blocker)
  - Notes: DONE. Gate PASS on the running build: open 5.7-5.8 % / 351-426 ms, close 0 % / 216-233 ms, widen 0.1 % / 225-234 ms, retract 5.8 % / 427-434 ms, hover scale 14 % pulse, press 3.6 %, content in 50-60 ms behind the shell. Frame intervals steady 16.7 ms (60 Hz panel, max 17.2 ms, no drops). CI green a62a883 (451 tests). Hover shadow fade has no log channel (fixed easeOut).

- [x] **M3 — Now Playing live (store + views on existing cores)**
  - Acceptance: `tools/typecheck.sh && tools/build-local.sh && tools/ci-green.sh`
  - Verify: run the build with music playing; art, title marquee, bars and controls visible and working
  - Notes: DONE. mediaremote-adapter v0.9.1 (tag ca788dc, BSD-3-Clause, THIRD-PARTY-NOTICES.md) via /usr/bin/perl, Spotify scripting fallback opt-in, Music.app skipped (scripting broken on recent macOS). Adapter `get` works on 27.2.1. Watchdog + stale-pid cleanup: no orphan after kill -9. Paused 20 s retracts. Visual gate (held snapshots + pixel checks) passes; peek redesigned below the notch band, cap 300 pt. CI green 7eb4dbf. Unverified on a live session: scrubber drag and controls against real media.

- [x] **M4 — AI bar streaming + thinking shimmer + history**
  - Acceptance: `tools/typecheck.sh && tools/build-local.sh && tools/ci-green.sh`
  - Verify: streaming against a local mock SSE server shows tokens arriving live in the notch
  - Notes: DONE. End to end against tools/mock-sse.py: 40 deltas arrived from +19 ms to +1966 ms (incremental), ai_done +2016 ms. Thinking sweep, per-chunk fade, island orb, answer peek, history (Up/Down) + toggle. Behaviour changes: panel no longer pinned while an answer streams (so it can collapse to the orb); Esc stops the answer first, second Esc closes. Fixes: history toggle off now deletes stored history at once (security review); ChunkRuns future-run bug caught by CI. CI green 34abe86. Unverified: real key events, Reduce Motion paths, music+AI together on a live player.

- [ ] **M5 — Visuals: demo video + stills from the real build, README, CHANGELOG**
  - Acceptance: `test -s docs/media/demo.mp4 && test -s docs/media/hero.png && tools/ci-green.sh && ~/humanizer/bin/humanize lint README.md`
  - Verify: watch the demo end to end
  - Notes: fresh-context adversarial review of the full diff before asking for the tag.

## Blockers

- **gh token lacks `workflow` scope** (push of release.yml rejected). Ayman runs: `gh auth refresh -h github.com -s workflow`, then push branch `v0.5-release-dispatch` content (cherry-pick its last commit's release.yml hunk onto v0.5-kinetic). Not blocking M2-M4.
- **Screen Recording permission** for the terminal is off (screencapture returns wallpaper only). Needed for M5 demo video only. Ayman enables it in System Settings > Privacy & Security > Screen & System Audio Recording.

---

# v0.6 "Everywhere" (overnight run started 2026-12-13 22:53, GRO-508 follow-up)

Ayman's ask (2026-12-13 night): improve everything, above all spacing and text placement; make it right for
every variant on Mac; build Windows and Linux versions too; run unattended all night.

**Resume here:** M7 (M7a layout gate done, red as intended; M7b tokens and fixes next)

## Ground rules for the night
- Branches: `v0.5-kinetic` stays as reviewed (only CI, the release-dispatch commit, docs). Mac polish on
  `v0.6-polish` (worktree `../gh-notch-polish`, owns PROGRESS.md). Windows and Linux on `v0.6-cross`
  (worktree `../gh-notch-cross`, everything under `cross/` plus its CI workflow). Polish merges into cross
  with `git merge` when the spacing tokens land. Never force-push, never `git add -A`.
- Waits for Ayman: merging to main, any tag or release, signing or anything that costs money, making
  anything public beyond the repo as it is.
- Only the polish track launches the Mac app (one `gh-notch.dev` at a time).
- Stack for Windows and Linux: Tauri 2 (Rust + TypeScript). Small installers, transparent always-on-top
  windows, OS media APIs reachable from Rust (Windows GSMTC, Linux MPRIS). Design tokens are generated
  from the Swift sources so all three platforms share one set of numbers.

## Milestones
- [x] **M6 — Close v0.5.** CI green on the v0.5 head with the release-dispatch commit pushed; M5 ticked.
  - Acceptance: `cd ../gh-notch && tools/ci-green.sh`
  - Notes: DONE. CI green on 091694e. CI had hung 3 h on a test race (artwork gate released before the decode waited); fixed with a pre-opened gate, a wait in the test, and a 25 min step timeout in ci.yml.
- [ ] **M7 — Spacing and type system (Mac).** `NotchSpacing` and `NotchType` tokens (4 pt grid, insets,
  section rhythm, baselines); every view uses them; the defects in the design audit fixed; a layout gate
  that measures insets, symmetry and baselines on the held snapshots.
  - Acceptance: `tools/typecheck.sh && tools/typecheck-tests.sh && tools/motion-gate.sh && tools/visual-gate.sh && tools/layout-gate.sh`
- [ ] **M8 — Every Mac variant.** Snapshot matrix over notch sizes (14 in, 16 in, notchless, external),
  locales and clocks (en_US 12 h, it_IT, de_DE, ja_JP), long titles, low battery, Reduce Motion, Increase
  Contrast; nothing clipped, overlapping or off-grid.
  - Acceptance: `tools/variant-gate.sh`
- [x] **M9 — Windows and Linux core.** `cross/` Tauri app: top-centre island, collapsed clock and battery,
  hover and click to expand on the same springs, DPI and multi-monitor aware, Reduce Motion honoured.
  - Acceptance: `cd ../gh-notch-cross/cross && pnpm test && cargo test --manifest-path src-tauri/Cargo.toml`
  - Notes: DONE locally (`scripts/check-local.sh` exit 0, ~680 vitest + ~200 cargo tests). Slices X0, A1-A9, B1-B8 on v0.6-cross. Shared fixtures from a Swift oracle (9 files, selftest proves drift fails). Windows code cross-checked, Linux platform code first compiled in CI (M11). Decisions in cross/ARCHITECTURE.md 8.1.
- [x] **M10 — Windows and Linux features.** AI bar (local commands from shared fixtures, SSE streaming,
  history with the Mac privacy rules, key in the OS keyring), Now Playing (GSMTC, MPRIS), battery.
  - Acceptance: same as M9, plus the shared command fixtures pass on Swift and TypeScript.
  - Notes: DONE locally. AI streaming (rustls, tls-ring feature), history/settings/keyring with both Mac privacy bugs as tests, GSMTC + MPRIS media, settings window, autostart off by default. Settings and history files 0600/0700 (security review). Not run on a real Windows or Linux desktop.
- [ ] **M11 — Cross CI, installers, visual proof.** Workflow on windows-latest and ubuntu-latest: tests,
  NSIS/MSI and AppImage/deb as artifacts, a screenshot of the running app from each runner; Playwright
  DPI matrix (1x, 1.25x, 1.5x, 2x, light and dark) on this Mac.
  - Acceptance: cross workflow green on the pushed head, artifacts present.
- [ ] **M12 — Docs, review, morning report.** README platforms section, DEVELOPMENT for cross, fresh
  critic review of both branches, a short report for Ayman, `dod-log`.

## Mac fixes found overnight (fold into M7/M8)
- `NowPlayingLogic.timeLabel` traps on a huge or non-finite duration (found by the cross oracle with 1e19).
  An adapter payload with a broken duration would crash the app: clamp and guard non-finite values, add a test.

## Blockers
(none yet)
