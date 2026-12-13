# Development Setup

This guide covers everything you need to build gh-notch from source and contribute code.

---

## Prerequisites

| Tool | Version | Notes |
|---|---|---|
| Xcode | 16.0+ | Required. Download from Mac App Store or developer.apple.com |
| macOS | 14.0 Sonoma+ | Earlier versions will not work (notch APIs require Sonoma) |
| XcodeGen | Any | Required, the `.xcodeproj` is generated, not committed. `brew install xcodegen` |
| SwiftLint | Any | Optional but recommended, `brew install swiftlint` |
| Git | Any | Comes with Xcode Command Line Tools |

---

## Build steps

```bash
# 1. Clone the repo
git clone https://github.com/aymandakirgh/ghnotch.git
cd ghnotch

# 2. Generate the Xcode project from project.yml
xcodegen generate

# 3. Open it
open gh-notch.xcodeproj

# 4. Set your signing team
# Xcode → gh-notch target → Signing & Capabilities → Team → select your Apple ID

# 5. Build and run
# Cmd+R  (or Product → Run)
```

The app runs as a menu-bar / notch app, no Dock icon will appear. After launch,
look at the notch area: you'll see a collapsed black pill that expands into a
panel on hover or click. (Features mount into that panel in later slices.)

> **Why XcodeGen?** The `.xcodeproj` is generated from `project.yml` and is
> git-ignored, so there are no merge conflicts on project file internals. Edit
> `project.yml` (targets, build settings, Info.plist keys) and re-run
> `xcodegen generate`, never hand-edit the generated project.

---

## Building without Xcode

A Mac with only the Command Line Tools can build, run and gate the app. XCTest is the one thing it cannot run, so the test suite stays on CI.

```bash
tools/typecheck.sh          # swiftc -typecheck of the whole app module
tools/typecheck-tests.sh    # type-checks the tests against a stub XCTest (tools/xctest-stub)
tools/build-local.sh        # builds build/gh-notch.app with swiftc, ad-hoc signed
build/gh-notch.app/Contents/MacOS/gh-notch
```

`build-local.sh` compiles every Swift file with DEBUG flags, derives `Info.plist` from `project.yml` and gives the bundle the id `company.gh.notch.dev`, so it never shares preferences or permission grants with a released install. The adapter framework is built by `tools/build-adapter.sh` (needs `cmake`, `brew install cmake`).

**SDK pin.** `tools/lib/sdk.sh` chooses the SDK. The macOS 27 SDKs in the Command Line Tools declare SwiftUI's `@State` as a macro, and the plugin that expands it (`SwiftUIMacros`) ships only with Xcode, so every file using `@State` fails. The script picks the newest SDK that compiles a three-line `@State` probe, which is MacOSX26.5 on the test machine, and caches it in `build/.sdk`. Delete that file to probe again, or set `GHNOTCH_SDK=<path>` to force one. If you write new code with `@State`, expect it to compile against the pinned SDK and, on CI, against the real one.

**SwiftLint.** On a Command Line Tools install SwiftLint cannot find sourcekitd by itself. Run it as `TOOLCHAIN_DIR=/Library/Developer/CommandLineTools swiftlint`.

### DEBUG flags

These exist only in DEBUG builds, which is what `build-local.sh` makes.

| Flag | What it does |
|---|---|
| `--demo` | Plays the scripted run on the real state machine: hover, open, close, press, widen, retract and the Now Playing steps (`np_*`), twice, then quits. |
| `--demo-ai` | Plays the AI bar script (`ai_open` to `ai_peek`) on a fake streaming dispatcher. No network, no Keychain. |
| `--ai-query "<text>"` | Submits one query through the real dispatcher against the configured endpoint (`tools/mock-sse.py` is a local SSE server for this). |
| `--demo-reel` | Plays the script used for the README demo video. |
| `--demo-hold <step>` | Runs the script up to that step and leaves the island on screen, for looking at a settled state. |
| `--snapshot <dir>` | With `--demo` or `--demo-hold`, writes PNGs of the panel's own views (no Screen Recording permission needed). |
| `--record <dir> [--fps N]` | Renders the run frame by frame into `<dir>` through `cacheDisplay`, for the demo reel. It needs no Screen Recording permission. |
| `--time-scale <factor>` | DEBUG only. Slows animations and demo timers by the factor, so a recording can show the motion. |

`GHNOTCH_MOTION_LOG=<path>` writes a JSONL motion log: one line per shape frame `{t, ch, v}` and one per demo event `{t, ev}`. The gates read it.

### Gates

Run these before pushing a motion or UI change. Each exits non-zero on a miss.

- `tools/motion-check.sh` proves the spring constants in `MotionTuning` analytically (overshoot and settle time per role).
- `tools/motion-gate.sh` runs `--demo` with the motion log and measures overshoot, settle time, tween frames and content timing on the running build against the targets in `MotionTuning`. It writes `motion-report.md`.
- `tools/visual-gate.sh` runs `tools/snapshot.sh` (the full demo plus held steps) and `tools/visual-check.py` over the PNGs and raw pixels: opaque fill, collapsed island equals the notch rectangle, peek layout, expanded panel with music, text contrast, and the AI bar's thinking, streaming, orb and peek states. It needs a real display.
- `tools/ci-green.sh [--wait]` exits 0 only if the CI run for the current HEAD concluded success.
- `tools/render-reel.sh` renders the demo reel into `docs/media/`.
- `tools/motion-log-selftest.sh` checks that the motion log itself still records every event.

Motion values live in `MotionTuning` and nowhere else. If a gate fails, change the constant and rerun `motion-check.sh` first, because it is the fast one.

---

## Project structure

```
gh-notch/
├── project.yml                     # XcodeGen spec (source of truth for the project)
├── .swiftlint.yml
├── gh-notch/
│   ├── App/
│   │   ├── gh_notchApp.swift       # @main entry point
│   │   └── AppDelegate.swift       # NSApplicationDelegate, panel boot + screen observer
│   ├── Notch/
│   │   ├── NotchGeometry.swift     # safeAreaInsets sampling + fallback (no hardcoded sizes)
│   │   ├── NotchPanel.swift        # NSPanel positioning + level + collection behavior
│   │   ├── NotchViewModel.swift    # @Observable expand/collapse state + frame math
│   │   └── NotchView.swift         # SwiftUI root (collapsed pill ↔ expanded surface)
│   ├── Features/                   # (later slices) AICommandBar, MediaControls, Calendar, …
│   ├── Settings/                   # (later slice) SwiftUI settings window
│   └── Resources/
│       └── Info.plist              # LSUIElement = YES
└── gh-notchTests/
    └── NotchViewModelTests.swift
```

The `Features/`, `Settings/`, and `Extensions/` groups are not yet populated , 
the foundation slice ships the notch substrate only. See the roadmap in the
README for what lands next.

---

## Architecture notes for contributors

- **SwiftUI + AppKit hybrid.** Use SwiftUI for all views. Drop to AppKit (`NSPanel`, `NSScreen`, `NSEvent`) only where SwiftUI has no equivalent.
- **No force-unwraps** in any non-test code path. Use `guard let` and handle the nil/error case explicitly. Enforced by SwiftLint (`force_unwrapping` is an error).
- **Privacy by default.** If a feature touches user data (calendar, clipboard, microphone), gate it behind a permission check and explain the request in plain language.
- **Notch geometry is sampled at runtime** from `NSScreen.safeAreaInsets.top`, never hardcode pixel values. See `NotchGeometry.swift`.
- See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for deeper technical context.
- See [docs/AI-COMMAND-BAR.md](docs/AI-COMMAND-BAR.md) for the AI feature design spec.

---

## Running tests

```bash
# From the project root, after xcodegen generate
xcodebuild test -scheme gh-notch -destination 'platform=macOS'
```

Or run them from Xcode with Cmd+U.

---

## Running SwiftLint

```bash
# From the project root
swiftlint

# Auto-fix where possible
swiftlint --fix
```

SwiftLint config lives in `.swiftlint.yml`.

---

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the full contributing guide including branch naming and PR checklist.
