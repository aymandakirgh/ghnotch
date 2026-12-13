# gh-notch

**Your Mac's notch, reimagined. Now Playing, a streaming AI command bar, calendar and a file shelf in one place. Free. Open source. MIT.**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue) ![Swift](https://img.shields.io/badge/Swift-5.9%2B-orange) ![License: MIT](https://img.shields.io/badge/license-MIT-green) ![Status: alpha](https://img.shields.io/badge/status-alpha-orange) ![CI](https://github.com/aymandakirgh/ghnotch/actions/workflows/ci.yml/badge.svg)

![gh-notch on a notched MacBook](docs/media/hero.png)

> **Status: alpha, v0.5 "Kinetic" (in development, not tagged yet).** The island moves on one spring, Now Playing is in, with animated bars that are not audio-reactive yet, and the AI command bar streams its answers. The notch foundation, calendar, file shelf, swipe gestures, multi-display support and battery HUD shipped earlier. Custom HUDs, live activities and notification mirroring are still planned; the ladder to v1.0 lives in [docs/PARITY-ROADMAP.md](docs/PARITY-ROADMAP.md). The version history is in [CHANGELOG.md](CHANGELOG.md). Follow [Releases](https://github.com/aymandakirgh/ghnotch/releases) to track progress.

![gh-notch demo](docs/media/demo.gif)

The GIF is a cut of the full-quality video: [docs/media/demo.mp4](docs/media/demo.mp4).

---

## Features

The table further down is the v1.0 vision. For what works today, see the [Roadmap](#roadmap): shipped items are checked.

### AI Command Bar: the differentiator (shipped)
Type any command directly in the notch. gh-notch parses it locally first (math, word and character count, text transforms, date, all on-device), then sends anything else to an AI agent of your choice (Ollama, OpenAI, or any OpenAI-compatible endpoint). Your endpoint, your key, your data. Answers stream in token by token: a thinking sweep runs until the first token, the text grows as it arrives, and if you collapse the panel mid-answer the island shows an orb and peeks the first line of the answer when it is done. Up and Down walk your last 50 queries, and a Settings toggle turns history off. A badge shows whether a result was resolved on-device or sent to your model. Nothing leaves your Mac unless you configure an endpoint.

![The streaming AI bar](docs/media/ai-bar.png)

### Now Playing and animated bars (shipped in v0.5)
Album art and animated bars appear in the island when something plays, a peek shows on track change, and the expanded player has the art, a scrolling title, a scrubber and transport controls. It reads the system session through the bundled mediaremote-adapter. Spotify scripting is an opt-in fallback in Settings; when it is on, gh-notch downloads the cover image from Spotify's CDN (i.scdn.co, https only), and nothing else leaves your Mac. Pausing keeps the island for 20 seconds, then it retracts.

![Now Playing in the notch](docs/media/now-playing.png)

### Motion (shipped in v0.5)
Width, height and every corner of the island ride one spring. It opens with a small overshoot, closes faster than it opens without one, and the content fades in a beat behind the shell. Hover and press have their own springs. The numbers are measured on a running build by a gate in `tools/`, see [DEVELOPMENT.md](DEVELOPMENT.md).

### Battery HUD (shipped)
Battery indicator with charge level, charging state and time-remaining estimate.

### Calendar (shipped in v0.2)
Your next event, always visible in the collapsed bar; expand for today's agenda. EventKit access is requested lazily, only when you open the panel, and your calendar data never leaves your Mac. Reminders and a mini-calendar are still planned.

### File Shelf with AirDrop (shipped in v0.3)
Drag files into the expanded panel to hold them; they are staged into a managed folder so they survive relaunch. Drag them back out to Finder or any app, or share and AirDrop straight from a shelf chip. Per-item remove and clear-all, with a max-N cap.

### Custom HUD (planned, v0.6)
Replaces the default macOS brightness and volume overlay with a notch-native HUD.

---

## gh-notch vs alternatives

As of December 2026. Competitor columns are facts from each project's public pages at that date and can go stale; open an issue if one is wrong. gh-notch's column is what the code does today.

| Feature | gh-notch (v0.5, in development) | Boring Notch | NotchNook | Alcove |
|---|---|---|---|---|
| Price | **Free** | Free | Paid | $13.99 |
| AI Command Bar | **Yes, streaming** | No | No | No |
| Open Source | **MIT** | GPL | Closed | Closed |
| Now Playing | **Yes** | Yes | Yes | Yes |
| Calendar | **Yes** | No | Yes | Yes |
| File Shelf | **Yes** | No | Yes | No |
| Battery HUD | **Yes** | Yes | Yes | Yes |
| Custom HUD | Planned | No | No | Yes |
| Local AI (Ollama) | **Yes** | N/A | N/A | N/A |

Boring Notch, NotchNook and Alcove are trademarks of their owners. gh-notch is not affiliated with them.

---

## Requirements

- macOS 14 Sonoma or later
- Apple Silicon or Intel Mac (notch optional: it degrades to a top-center bar without one)
- Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) to build from source, or only the Command Line Tools for the local build described in [DEVELOPMENT.md](DEVELOPMENT.md)

---
## Installation

### Download the app

Grab the latest `.dmg` from the [**Releases**](https://github.com/aymandakirgh/ghnotch/releases) page. Each tagged version is built automatically by CI.

> **Early builds are unsigned.** Until the project is code-signed and notarized (tracked in [RELEASING.md](RELEASING.md)), macOS Gatekeeper will warn on first launch. To open an unsigned build: **right-click the app → Open → Open**. You only do this once.

### Homebrew

A Homebrew cask ships in [`Casks/gh-notch.rb`](Casks/gh-notch.rb). Once the first release is published it can be installed via a tap:

```bash
brew tap aymandakirgh/tap https://github.com/aymandakirgh/homebrewtap
brew trust --cask aymandakirgh/tap/gh-notch
brew install --cask gh-notch
```

Recent Homebrew versions ignore casks from third-party taps until you trust them, which is what the middle line does. It trusts this one cask, not the whole tap.

(Until a signed build is available in the official homebrew-cask, the tap is the supported path.)

### Build from source

```bash
git clone https://github.com/aymandakirgh/ghnotch.git
cd ghnotch
brew install xcodegen      # the .xcodeproj is generated, not committed
xcodegen generate
open gh-notch.xcodeproj     # Xcode 16+
```

Set your signing team in **Signing & Capabilities**, then **⌘R**. See [DEVELOPMENT.md](DEVELOPMENT.md) for the full guide.

---

## Roadmap

Tracked release by release. `[x]` is shipped, `[ ]` is planned.

### v0.1 Foundation and AI command bar
- [x] Notch panel foundation: `NSPanel` above the menu bar, runtime notch geometry, expand and collapse
- [x] AI Command Bar: local commands (math, counts, transforms, date)
- [x] AI Command Bar: remote dispatch (OpenAI, Ollama, any OpenAI-compatible endpoint)
- [x] Settings window: endpoint config, API key stored in Keychain
- [x] Battery HUD: level, charging state, time estimate
- [x] CI (build, test, lint) and a tag-to-DMG release pipeline

### v0.2 Calendar
- [x] Calendar: next event in the collapsed bar and today's agenda when expanded
- [ ] Reminders and mini-calendar

### v0.3 Files
- [x] File Shelf: drag-in, drag-out, AirDrop, persistence across relaunch

### v0.4 The Morph
- [x] State-machine core (collapsed, peek, activity, HUD, expanded) with priority and auto-dismiss rules
- [x] Spring-driven island morph in a fixed panel, Reduce Motion respected
- [x] Swipe gestures: two-finger swipe down opens, up closes (trackpad and Magic Mouse)
- [x] Multi-display: built-in only or all displays, pill on notchless screens, clamshell fallback
- [x] Settings tabs: launch at login, hover delay, notch-width override, per-feature toggles
- [x] Content-driven expanded height, event-driven battery and calendar monitors

### v0.5 Kinetic *(current, in development)*
- [x] Motion engine: one spring for size and every corner, open and close asymmetry, staged content, hover and press
- [x] Now Playing: adapter route, opt-in Spotify fallback, controls, scrubber, track-change peek, paused timeout
- [x] Animated bars in the island (not audio-reactive yet)
- [x] Streaming AI bar: thinking sweep, streamed answers, island orb, answer peek, query history
- [x] Developer tooling: local build without Xcode, motion and visual gates, demo reel
- [ ] Tagged DMG, signed and notarized (waits on an Apple Developer account)

### The road to v1.0 ([full plan](docs/PARITY-ROADMAP.md))
- [ ] v0.6 Customizable HUDs (volume, brightness, backlight, caps lock) and camera and mic privacy dots
- [ ] v0.7 Live activity engine (timers, downloads, device connect, calendar countdown)
- [ ] v0.8 Notification mirroring in the notch
- [ ] v0.9 Lock-screen widgets (experimental) and a delight pass
- [ ] v1.0 Performance gate, launch

---

## Free & open — forever

gh-notch is and will remain **free and open source under the [MIT license](LICENSE)**. No paid tiers, no ads, **no telemetry**. Your AI queries go only to the endpoint *you* configure; everything the local handlers resolve never leaves your Mac. Contributions welcome.

---

## Contributing

Pull requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first. For architecture context, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md); to cut a release, see [RELEASING.md](RELEASING.md).

---

## License

[MIT](LICENSE). Use it, change it, ship it.

**Third-party code.** gh-notch bundles mediaremote-adapter (BSD-3-Clause). The license text and pinned version are in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

---

*Questions or want to collaborate? → [growthackers.io](https://growthackers.io)*
