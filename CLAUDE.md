# gh-notch — Claude Code working context

## What this is
**gh-notch** is a free, open-source macOS **notch utility** (SwiftUI + AppKit, macOS 14+, no Dock icon via `LSUIElement`). A borderless `NSPanel` lives at the notch:
- **Collapsed:** a thin menu-bar-level bar — **time to the left** of the camera, **battery to the right** (transparent, reads as part of the menu bar).
- **Expanded** (hover the notch, or click): a dropdown below the notch with an **AI command bar** (local-first; dispatches to a user-configured OpenAI/Ollama-compatible endpoint), **clock/date**, **battery**, and a **Settings** gear.
- Closes on Esc, click-outside, or when the pointer leaves (unless the command bar is in use).

## Your mission
Take it from "works but rough" to a **polished, genuinely useful, beautiful** notch app — NotchNook / Boring Notch quality.

**Verification reality (updated 2026-12-13): this machine has Command Line Tools only, no Xcode.app, and the app still builds and runs.** SwiftUI compiles with `swiftc`, so `tools/build-local.sh` makes `build/gh-notch.app` and you can launch it and look at the notch. The loop is: change, `tools/typecheck.sh`, `tools/build-local.sh`, run it (`--demo`, `--demo-hold <step>`, `--snapshot`), then the gates (`tools/motion-check.sh`, `tools/motion-gate.sh`, `tools/visual-gate.sh`), commit, push, CI green. XCTest is CI-only: `tools/typecheck-tests.sh` type-checks the tests but cannot run them, so pure logic is also spot-checked in a scratch harness. The SDK is pinned by `tools/lib/sdk.sh` because the macOS 27 SDKs make `@State` a macro that needs Xcode. Screen capture of the live screen needs the Screen & System Audio Recording permission for the terminal; `--snapshot` renders the panel's own views and does not. Details in DEVELOPMENT.md.

## Build / run / test
Local full builds require **full Xcode 16** (NOT currently installed — see above) and:
```bash
brew install xcodegen swiftlint create-dmg librsvg
```
- The `.xcodeproj` is **generated** from `project.yml` and git-ignored — never commit it.
- Generate + open: `xcodegen generate && open gh-notch.xcodeproj`, then ⌘R.
- CLI build: `xcodebuild -scheme gh-notch -configuration Debug -destination 'platform=macOS' build`
- The app is `LSUIElement` (no Dock icon) — after launch, look at the **notch**.
- Tests: `xcodebuild test -scheme gh-notch -destination 'platform=macOS'` — keep them green.
- Lint: `swiftlint` — `force_unwrapping` is an **error**; no force-unwraps in non-test code.

## Architecture (key files)
- `gh-notch/App/` — `gh_notchApp.swift` (`@main`, Settings scene), `AppDelegate.swift` (accessory app, boots `NotchPanel`, re-positions on screen changes).
- `gh-notch/Notch/`
  - `NotchGeometry.swift` — samples `NSScreen.safeAreaInsets`/auxiliary areas for notch width+height; falls back to a top-center bar on non-notched displays. **Never hardcode pixel sizes.**
  - `NotchPanel.swift` — borderless non-activating `NSPanel` at `.screenSaver` level; `MouseAwareHostingView` (tracking area → auto-collapse on mouse-exit); click-away monitor.
  - `NotchViewModel.swift` — `@Observable`; computes collapsed (flanks the notch) and expanded (centered dropdown) frames; `pinnedOpen` keeps it open while typing.
  - `NotchView.swift` — SwiftUI root: collapsed flanking status + expanded surface.
- `gh-notch/Features/CommandBar/` — `ArithmeticEvaluator`, `CommandParser` (local commands: math, count/wc, upper/lower, date, help), `AIEndpoint`, `SecretStore` (Keychain), `SettingsStore` (UserDefaults + Keychain), `AIDispatcher` (OpenAI-compatible `/chat/completions`), `CommandBarView/ViewModel`.
- `gh-notch/Features/Battery/` — IOKit power source → `BatterySnapshot`. `gh-notch/Features/Clock/` — time/date.
- `gh-notch/Settings/SettingsView.swift` — AI endpoint config (⌘,).
- `gh-notchTests/` — unit tests (geometry math, parser, dispatcher via stub URLProtocol, etc.).

## Current state (v0.5 "Kinetic", in development on `v0.5-kinetic`, GRO-508)
- Motion: `Notch/MotionTuning.swift` holds the spring constants per role (open, close, hover in and out, press, widen, retract, content in and out). `IslandShape` animates width, height and all four corner radii on one spring; `IslandGeometry` and `IslandContentStage` carry the sizes and the staged content. `NotchPalette` holds the text and fill colours.
- Now Playing: `Features/NowPlaying/`. The bundled mediaremote-adapter (BSD-3, vendored in `ThirdParty/`, listed in `THIRD-PARTY-NOTICES.md`) streams through `/usr/bin/perl`, with a watchdog and a stale-pid sweep. Spotify scripting is an opt-in fallback. Music is a resting activity in the state machine; paused music retracts after 20 s.
- AI bar: SSE streaming (`SSEParser`, `ChatStreamDecoder`, `AIDispatching.stream`), thinking sweep, island orb, answer peek, `CommandHistory` (50 entries, persistence toggle in Settings).
- Tooling: `tools/` has the local build, motion and visual gates, `mock-sse.py`, and the DEBUG demo (`gh-notch/Debug/`, `#if DEBUG` only).
- Still planned: HUD replacement (v0.6), live activities (v0.7), notification mirroring (v0.8). The pure cores for HUD and activities already exist (see STATUS.md). The v0.5.0 tag, the signed DMG and merging to `main` wait on Ayman.

### Previous state (v0.3.0)
File Shelf (v0.3.0): `Features/Shelf/` mirrors the Battery/Calendar pattern — `FileSource` protocol
(`DiskFileSource` stages into per-item UUID subdirs under Application Support + a JSON index;
`FakeFileSource` for tests/previews), pure `ShelfLogic` (newest-first, dedupe, max-N cap) +
`FileMetadata` (human size, UTType category → SF symbol), and an `@Observable @MainActor ShelfStore`
(async off-main staging, persistence across relaunch). UI: a Shelf section in the expanded panel with
chips (icon + name + size + remove), clear-all, dashed empty state, drag-IN (`.onDrop` [.fileURL]),
drag-OUT (`.onDrag` NSItemProvider), and share/AirDrop (`NSSharingServicePicker` via NSViewRepresentable).
35 shelf tests; FS is exercised for real in CI. The expanded panel is now ~410pt tall — a future
scroll/section-collapse restructure is warranted.

### Previous state (v0.2.0)
Calendar feature (v0.2.0): `Features/Calendar/` mirrors the Battery pattern — `CalendarService`
protocol (`EventKitCalendarService` + `FakeCalendarService`), pure `CalendarLogic`/`CalendarFormatting`
(fully unit-tested: sorting, timezone day-windowing, relative formatting, en_IT 24h), and an
`@Observable @MainActor CalendarModel` (lazy permission, requested on expand). UI: a collapsed
next-event chip + an expanded "Today" agenda with empty/denied states. NSCalendars(FullAccess)UsageDescription
+ a calendar entitlement are wired. EventKit access is requested only when the panel is expanded.

### Previous state (v0.1.5)
Functional: flanking collapsed status, hover/click open, auto-hide, command bar (local + remote), Settings, battery, clock. CI (build+test+lint) and Release (tag `v*` → DMG → Homebrew tap `aymandakirgh/tap`) pipelines work. DMG is **unsigned** (right-click → Open) until there's a paid Apple Developer account — see `RELEASING.md`.

v0.1.5 polish pass shipped: real app icon (generated in `tools/AppIconGenerator/`); tighter, click-through collapsed placement (`sideWidth = 96`); premium dropdown (drop-from-notch animation, softer corners, gear hover, consistent rounded/monospaced numerals); command bar with live on-device preview, copy button, empty-state hint chips, and new local commands (reverse, base64/unbase64, `<n>% of <m>`). Also fixed: xcodegen Info.plist version clobber, so the DMG reports `MARKETING_VERSION`.

## Known rough edges — improve, verifying each visually
1. The collapsed click-through (only the time/battery are interactive; empty flanks pass clicks to the menu bar) is reasoned-correct but not yet verified on a real notched display — confirm it when a build is runnable.
2. Real features (roadmap): media controls / now-playing, calendar next-event (EventKit, lazy permission), file shelf (drag-drop + AirDrop), system HUD.

## Rules
- Conventional commits; push to `main` (CI runs). Release by pushing a tag (`v0.1.5`, …) → Release workflow builds the DMG.
- No force-unwraps; tests green; SwiftLint clean; runtime notch geometry sampled, not hardcoded.
- **Privacy-first:** local commands never leave the device; remote queries go only to the user's configured endpoint.
- After any visual change: build with `tools/build-local.sh`, run it, verify, then run the gates before continuing.
- Motion values (springs, delays, scales) live only in `MotionTuning`. Never put a literal duration, response or damping fraction in a view. If a number must change, change it there and rerun `tools/motion-check.sh` and `tools/motion-gate.sh`.
- Paddings, gaps, font sizes and line heights come only from `NotchSpacing` and `NotchType` (`gh-notch/Notch/`), never as literals in a view: `.padding(NotchSpacing.panelSide)`, `.notchType(.callout)`. `tools/no-layout-literals.sh` fails on a literal and prints how many files it inspected. `tools/layout-spec.json` has no numbers: `tools/layout-check.py` reads them from `NotchSpacing.swift`, so changing a token there moves the gate with it. After a spacing change, run `tools/layout-gate.sh`.
- Colours come from `NotchPalette` tokens, not system `.primary` or ad-hoc `.white.opacity(x)`.
- Before calling a UI or motion change done: `tools/typecheck.sh`, `tools/typecheck-tests.sh`, `tools/motion-check.sh`, `tools/motion-gate.sh`, `tools/visual-gate.sh`, `tools/layout-gate.sh`, `tools/no-layout-literals.sh` all exit 0, and `tools/ci-green.sh` for the pushed HEAD.
- Clean-room per `docs/LICENSING-POLICY.md`: no GPL source opened, no Alcove code or assets. Vendored code gets an entry in `THIRD-PARTY-NOTICES.md`.
