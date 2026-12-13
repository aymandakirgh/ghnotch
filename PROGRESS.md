# PROGRESS — gh-notch v0.5 "Kinetic" (GRO-508)

**Resume here:** M1 (not started)
**Updated:** 2026-12-13 16:20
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

- [ ] **M1 — Local build + capture harness + manual DMG workflow**
  - Acceptance: `tools/typecheck.sh && tools/build-local.sh && test -x build/gh-notch.app/Contents/MacOS/gh-notch && tools/motion-log-selftest.sh`
  - Verify: same as acceptance
  - Notes: `release.yml` gains `workflow_dispatch` + `actions/upload-artifact` of the DMG. App gains a DEBUG-only motion log (env `GHNOTCH_MOTION_LOG=<path>` writes per-frame animatable values as JSONL) and a `--demo` launch arg that cycles states on a timer.

- [ ] **M2 — Motion engine (continuous-corner shape, role springs, staged content)**
  - Acceptance: `tools/typecheck.sh && swift tools/motion-check.swift && tools/motion-gate.sh && tools/ci-green.sh`
  - Verify: same as acceptance; plus a screen recording of the running build reviewed frame by frame
  - Notes:

- [ ] **M3 — Now Playing live (store + views on existing cores)**
  - Acceptance: `tools/typecheck.sh && tools/build-local.sh && tools/ci-green.sh`
  - Verify: run the build with music playing; art, title marquee, bars and controls visible and working
  - Notes: source route depends on the MediaRemote licence check (macOS 15.4+ blocks direct access).

- [ ] **M4 — AI bar streaming + thinking shimmer + history**
  - Acceptance: `tools/typecheck.sh && tools/build-local.sh && tools/ci-green.sh`
  - Verify: streaming against a local mock SSE server shows tokens arriving live in the notch
  - Notes:

- [ ] **M5 — Visuals: demo video + stills from the real build, README, CHANGELOG**
  - Acceptance: `test -s docs/media/demo.mp4 && test -s docs/media/hero.png && tools/ci-green.sh && ~/humanizer/bin/humanize lint README.md`
  - Verify: watch the demo end to end
  - Notes: fresh-context adversarial review of the full diff before asking for the tag.

## Blockers

_none_
