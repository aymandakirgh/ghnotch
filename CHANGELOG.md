# Changelog

All notable changes to gh-notch. Format: [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions are git tags (`vX.Y.Z`) and each tagged release ships a DMG built by CI. This file is permanent, the changelog never goes dark.

## [0.5.0] "Kinetic" (Unreleased)

The motion rework and the first live media surface. The island now moves on one spring, Now Playing is in, and the AI bar streams its answer. Every motion number below was measured on a running build (Mac17,4, notched 2880x1864 panel, macOS 27.2.1, 60 Hz) and is checked by a gate, not by eye.

### Added
- Motion engine: width, height and all four corner radii ride one spring, with continuous corners. Each role has its own constants in `MotionTuning` (open, close, hover in, hover out, press, widen, retract, content in, content out). Opening overshoots on purpose (5.7 to 5.8 % of the size step, settles in 351 to 426 ms) and closing does not (0 % overshoot, 216 to 233 ms), so the island closes faster than it opens. Widening settles in about 230 ms with 0.1 % overshoot, retracting undershoots 5.8 % and settles in about 430 ms.
- Staged content: the content starts 50 to 60 ms behind the shell and fades in from opacity 0, blur 10 pt and scaleX 0.75. On close it runs the same curve in reverse with no delay.
- Hover and press: hover scales the island to 1.06 with a 14 % pulse and fades a shadow in over 300 ms, hover out settles with 0.3 % bounce, press scales to 0.95 and springs back.
- Now Playing: the island widens with album art and animated bars when something plays, shows a peek on track change, and opens to a full player with a glow behind the art, marquee title and artist, a scrubber and transport controls. The accent colour is averaged from the artwork in linear light and lifted to a 4.5 contrast ratio on black.
- Now Playing source: the bundled mediaremote-adapter v0.9.1 (BSD-3-Clause, see `THIRD-PARTY-NOTICES.md`) runs through `/usr/bin/perl` and streams the system session. A watchdog and a stale-pid sweep make sure no adapter process outlives the app, including after `kill -9`. Spotify AppleScript control is an opt-in fallback in Settings. Music.app is not polled because its scripting is broken on recent macOS.
- The time, the next event and the battery stay in the menu bar while music is showing: under the music island, the paused grace period and the track peek they sit just outside the island's wings instead of vanishing until the music stops.
- Paused music keeps the island for 20 seconds, then it retracts. Resuming or a new track widens it again. Music is a resting activity in the state machine: a peek plays over it for 3 seconds, and HUD and the expanded panel outrank it.
- Streaming AI bar: answers arrive token by token over SSE (with a plain JSON fallback), a thinking sweep runs until the first token, and the answer text grows in the panel as it streams. If you collapse the panel mid-answer, the island shows an orb while the answer runs, and when the answer finishes the island peeks its first line.
- Command history: Up and Down in the command bar walk the last 50 queries. Duplicates and blank entries are skipped and the draft you were typing is kept. A Settings toggle turns persistence off, which also clears the stored copy.
- Developer tooling: `tools/build-local.sh` builds and runs the app with Command Line Tools only. A DEBUG motion log (`GHNOTCH_MOTION_LOG`) feeds `tools/motion-gate.sh`, which measures overshoot and settle time from the running build, and `tools/motion-check.sh`, which proves the spring constants analytically. `tools/visual-gate.sh` renders the panel's own views to PNG and runs pixel checks over them. `tools/ci-green.sh` reports whether CI is green for HEAD. A scripted demo (`--demo`, `--demo-ai`, `--demo-reel`) drives the real state machine, and `tools/render-reel.sh` turns it into the demo video. See DEVELOPMENT.md.
- Privacy: turning the history toggle off now drops the in-memory history as well as the stored copy, and turning it on starts empty, so commands typed while it was off can never reach disk later.
- Licence notice in the app: `THIRD-PARTY-NOTICES.md` is copied into `Contents/Resources` and `Credits.rtf` is generated from it for the About panel, so the BSD-3 notice ships inside the DMG.
- Two-instance safety: the adapter pid file is per app pid and the stale sweep skips any entry whose app is still running, so a second copy of gh-notch no longer kills the first one's adapter.
- Spotify cover art is fetched only over https from `i.scdn.co`.
- Third-party code: mediaremote-adapter is vendored in `ThirdParty/` with its license, listed in `THIRD-PARTY-NOTICES.md`.

### Changed
- Esc while the AI bar is thinking or streaming now stops the answer and keeps the panel open.
- Pinning: while an answer is thinking or streaming the panel no longer stays pinned open, so moving the pointer away collapses it onto the orb. Closing the panel does not cancel a running answer. Music peeks and activity changes are held back while an answer runs.
- The island no longer fills with a see-through grey while it opens. On a notched Mac the collapsed island is drawn as the notch rectangle, always opaque. On a notchless screen the fill switches on the instant the island opens.
- The peek sits below the notch band: a row with 28 pt art and a title over an artist marquee, as wide as its text, with a floor of the notch width plus 48 pt and a cap of 300 pt.
- Text colours come from one palette (`NotchPalette`) instead of system `.primary` and scattered white opacities.
- Expanded content reported its height in two layout passes, and the second one replaced the open spring mid-flight, which cut the overshoot to 0.1 %. The view model now ignores height updates unless the panel is expanded and reuses the settling spring for 0.6 s.

### For contributors
- On a Mac with only Command Line Tools, the macOS 27 SDKs declare SwiftUI's `@State` as a macro whose plugin (`SwiftUIMacros`) ships only with Xcode, so every file using `@State` fails to compile. `tools/lib/sdk.sh` picks the newest SDK that compiles a three-line `@State` probe (MacOSX26.5 here). Set `GHNOTCH_SDK` to override it.
- XCTest stays CI-only. `tools/typecheck-tests.sh` type-checks the test files against a stub module so a broken test shows up locally.
- The tag, the DMG and the Apple Developer account are not part of this entry: the date above stays `Unreleased` until the tag is pushed.

## [0.4.0] (2026-07-13) "The Morph"

The foundation rework everything after rides on (see `docs/PARITY-ROADMAP.md`).

### Added
- State-machine core: collapsed / peek / activity / HUD / expanded with priority rules (HUD > activity > peek, expanded outranks all), kind-tagged auto-dismiss timers, pin-aware collapse.
- Swipe gestures: two-finger swipe down opens, swipe up closes/dismisses; Magic Mouse supported (8× amplification); haptic tick on commit; momentum tails can never re-trigger.
- Multi-display: one panel per selected screen (built-in only, or all displays), drawn pill on notchless screens (185pt default), clamshell fallback, debounced rebuild on display changes.
- Settings tabs: General (launch at login, show-on displays, collapsed blend, hover delay, notch-width override), AI (unchanged), Features (per-section toggles; the status row stays on, it hosts the gear).
- Content-driven expanded height with a 60%-of-screen cap and internal scrolling; the fixed 410pt panel is gone.
- CHANGELOG.md (this file) and `docs/PARITY-ROADMAP.md` (the v0.4→v1.0 ladder).

### Changed
- The panel window is pre-sized to its maximum envelope and never resizes; expand/collapse is a pure SwiftUI spring morph (Reduce Motion falls back to a short fade). Hit-testing constrains events to the visible island so the envelope can't swallow clicks.
- BatteryMonitor is event-driven (IOKit power-source notifications + 5-minute safety poll; was a 30s poll). Calendar refreshes on `EKEventStoreChanged`. All models are `@MainActor`.
- Clicking a system permission dialog no longer collapses the panel from under it (click-away is pin-aware, a v0.2 bug).

### Fixed
- The stale in-repo Homebrew cask now points at the stable `releases/latest/download/gh-notch.dmg` asset instead of a 404ing v0.1.0 URL.

## [0.3.0] (2026-07) File Shelf

Drag files in to stage them (survives relaunch), drag out to Finder/apps, share/AirDrop per chip; 43 shelf tests; adversarial-review pass (21 findings fixed).

## [0.2.0] (2026-07) Calendar

Next event in the collapsed bar, today's agenda expanded; lazy EventKit permission (prompt only on expand); timezone-safe day windowing.

## [0.1.5] (2026-06) Polish

Real app icon, click-through collapsed placement, premium dropdown animation, command-bar live preview + new local commands (reverse, base64, percent-of).

## [0.1.0] (2026-06) Foundation

Notch panel above the menu bar (runtime-sampled geometry, no hardcoded models), AI command bar (local-first parse → optional OpenAI/Ollama-compatible endpoint, 🔒/☁️ provenance badges, Keychain-only key), battery HUD, clock, Settings; CI build+test+lint and tag→DMG release pipeline.
