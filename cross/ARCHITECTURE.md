# gh-notch for Windows and Linux: architecture and build plan

Status: plan, no production code yet. Branch `v0.6-cross`, everything lives under `cross/` plus
`.github/workflows/cross.yml`. The Mac app stays Swift and is the reference for behaviour.
Written 2026-12-13. Every crate version and licence below was read from crates.io or npm on that
date; every API marked "compile-verified" was type-checked by a probe crate on this Mac (probes in
the session scratchpad, not committed).

## 0. Goal and the two facts that shape everything

Goal: a Tauri 2 app that puts the same island at the top centre of the screen on Windows 10/11 and
on Linux (X11, Wayland with layer-shell, GNOME), with the Mac's springs, colours, state machine,
AI bar, history privacy rules, Now Playing and battery, tested against the same cases as the Swift
code.

Two findings from the probes decide the shape of the code:

1. **The `gtk-layer-shell` Rust crate cannot be used with Tauri 2.13.** Tauri 2.13.1 and wry 0.58
   depend on `gtk ^0.19`; `gtk-layer-shell 0.8.2` (latest) depends on `gtk ^0.18`. Both `gtk-sys`
   versions declare `links = "gtk-3"`, and cargo refuses the graph ("only one package in the
   dependency graph may specify the same links value"). Reproduced with `cargo generate-lockfile`.
   Decision: load `libgtk-layer-shell.so.0` at runtime with `libloading` (ISC) and call its C API on
   the raw `GtkWindow*` from `WebviewWindow::gtk_window()`. Bonus: when the library is missing the
   app degrades instead of failing to start.
2. **Platform code must be isolated to be checkable from this Mac.** `cargo check --target
   x86_64-pc-windows-msvc` works for Tauri, `windows`, `keyring` and `starship-battery`, with two
   fixes: reqwest must not use its default TLS (default `rustls` pulls `aws-lc-sys`, whose build
   script needs `windows.h`), and `tauri_build::build()` must be skipped in a cross check because
   it needs `llvm-rc` (not in Command Line Tools nor in rustup's `llvm-tools`). The Linux target
   cannot be checked for anything that touches GTK or WebKitGTK (pkg-config cross error in
   `glib-sys`), but pure-Rust Linux code (zbus, keyring, starship-battery, libloading) checks fine.
   So Linux-only logic lives in a crate with no GTK dependency.

## 1. Product shape per OS

Common to both: one borderless, transparent, always-on-top, non-focusable, taskbar-less window per
target display. Like the Mac `NotchPanel`, the window is a fixed envelope sized once per display
change (width = max(collapsed, expanded), height = collapsed height + 60 % of the work area height,
from `NotchLayout.panelFrame`); the island morphs inside it on the springs and the window never
resizes during an animation. Outside the island everything is click-through.

**No notch, so the collapsed state is a pill.** The Mac flanks are white text floating on a black
menu bar. On Windows and Linux the top of the screen is live content (title bars, browser tabs), so
floating white text would be unreadable on a light title bar. Decision: the collapsed island is the
Mac's notchless fallback geometry, `NotchGeometry.fallbackWidth` x `fallbackHeight` (185 x 32,
taken from tokens, never typed), black, top corners square, bottom radius from
`IslandGeometry.Style.collapsed`, with the time at the left inset and the battery at the right
inset inside the pill. Cost: the pill is slightly wider than a bare notch would need, and the
flanks are no longer transparent. Listed in open decisions in case Ayman wants the floating flanks.

Expanded, peek (music, AI answer) and activity states use the Mac sizes from `NotchLayout` with
`notchWidth = fallbackWidth`. Hover (after the Mac's `hoverDwell`) and click both expand; Esc,
click-away and pointer-leave close, unless pinned while typing; Esc stops a streaming answer first.

### 1.1 Windows variables

| Variable | Decision |
|---|---|
| Windows 10 vs 11 | Identical island on both. The island draws its own radii, so DWM rounding is switched off on the envelope with `DwmSetWindowAttribute(DWMWA_WINDOW_CORNER_PREFERENCE, DWMWCP_DONOTROUND)` and `shadow(false)` (compile-verified). No Mica on the island (it is pure black by design) and none on Settings in v1, so 10 and 11 look the same. Detect 11 as build >= 22000 for logging and font choice only. Font stack `"Segoe UI Variable Text", "Segoe UI", system-ui`. Minimum Windows 10 1809 (GSMTC). |
| Per-monitor DPI v2 at 100/125/150/175/200 % | tao already calls `SetProcessDpiAwarenessContext(PER_MONITOR_AWARE_V2)` (read in tao 0.38 `dpi.rs`). Placement is computed in physical pixels from the target monitor's rect and `scale_factor()`; sizes are set in logical units. Re-place on `WindowEvent::ScaleFactorChanged`. Hairlines are `1 / devicePixelRatio` CSS px, settled positions are rounded to device pixels so 125 % and 175 % stay crisp. |
| Taskbar bottom/top/left/right, auto-hide | `SHAppBarMessage(ABM_GETTASKBARPOS)` gives the edge and rect even when auto-hidden, `ABM_GETSTATE & ABS_AUTOHIDE` the mode (compile-verified). Bottom, left, right: island at the monitor's top edge. Top (Windows 10, or 11 with a third-party shell): island directly below the taskbar's full rect, auto-hidden or not, so hovering the top edge never fights the taskbar reveal. Horizontal centre is always the monitor centre (stable when a side taskbar auto-hides). |
| Multiple monitors, mixed DPI | Default "Primary display" = the OS primary; Settings offers "All displays" (one window per monitor). Port of `DisplaySelection` with `primaryOnly` replacing `builtInOnly`, same fallback chain (primary, then the monitor at origin, then the first). Monitor list re-read every 2 s and on `ScaleFactorChanged`, because Tauri emits no monitor-added event. Order of operations when moving between monitors with different DPI: set position, wait for the DPI change, then set the logical size. |
| Full-screen apps and games | Hide (real `SW_HIDE`, not transparent): a topmost overlay over a game breaks independent flip. Triggers: `SHQueryUserNotificationState` returns `QUNS_RUNNING_D3D_FULL_SCREEN`, `QUNS_BUSY` or `QUNS_PRESENTATION_MODE`, or the foreground window's rect covers the island's monitor and is not the shell. Checked on a `SetWinEventHook(EVENT_SYSTEM_FOREGROUND)` callback plus a 1 s poll. |
| Light / dark | The island is pure black in both (as on Mac, `NotchPalette`). Only the Settings window follows the OS theme (`prefers-color-scheme`). |
| High contrast | `SystemParametersInfoW(SPI_GETHIGHCONTRAST)` (compile-verified) sent to the frontend, OR-ed with the `forced-colors: active` media query. In high contrast the island uses `Canvas`/`CanvasText`, a 1 px `ButtonText` border, no blur, no glow, no accent. |
| "Animation effects" off | Reduce motion. Read `UISettings::AnimationsEnabled()` (WinRT, compile-verified) and `SPI_GETCLIENTAREAANIMATION`, OR-ed with `prefers-reduced-motion`. Reduce motion = `MotionTuning.reduceMotionDuration` ease-out, no overshoot, no content blur or scale. |
| Focus stealing | `focused(false)` + `focusable(false)` at creation: tao maps non-focusable to `WS_EX_NOACTIVATE` (read in tao source). On click into the command bar: `set_focusable(true)` then `set_focus()`; on collapse back to `set_focusable(false)`. Re-show after a full-screen hide through `ShowWindow(hwnd, SW_SHOWNOACTIVATE)` on the raw HWND, because tao only uses `SW_SHOWNOACTIVATE` when its don't-focus marker is set (unverified for re-shows, so do not rely on `show()`). |
| Click-through outside the island | `set_ignore_cursor_events(true)` by default, plus a cursor poll on a Rust thread: `GetCursorPos` at 60 Hz when the cursor is within 200 px of the island rect, 10 Hz otherwise; inside the island rect (sent by the frontend, CSS px times scale) it flips to `false` so the webview gets real pointer events. Click-away while expanded = `GetAsyncKeyState(VK_LBUTTON)` edge outside the rect, or window blur when the island had focus. Chosen over a shaped window (`SetWindowRgn`) because it uses supported Tauri API and needs no region updates during the spring. |
| Alt-Tab and taskbar | None: `skip_taskbar(true)`, and `WS_EX_NOACTIVATE` keeps it out of Alt-Tab. A tray icon (Settings, Quit) is the way back in, plus Quit in Settings. |
| Privacy in the webview | `incognito(true)` and `general_autofill_enabled(false)` on both webviews (both builder methods exist in tauri 2.13), `autocomplete="off"` and `spellcheck=false` on the command input, so WebView2 never writes typed commands to its profile. |

### 1.2 Linux variables

| Variable | Decision |
|---|---|
| X11 | Plain Tauri window: `always_on_top`, `skip_taskbar`, `decorations(false)`, `transparent`, GDK type hint `Dock`, positioned from the monitor work area. Needs a compositor for transparency (every mainstream desktop has one). |
| Wayland with layer-shell (KDE Plasma, Sway, Hyprland, other wlroots, Mir) | Native Wayland plus `libgtk-layer-shell.so.0` via `libloading`. Build the window with `visible(false)` (tao then calls `hide()`, so the GTK window is not realized yet), call `gtk_layer_init_for_window` (its header says it must run before the window is realized), then layer `TOP`, anchor `TOP`, exclusive zone `0` (respects a top panel), monitor = the chosen output, keyboard mode `NONE`, then `show()`. Layer `TOP` means a full-screen window covers the island with no detection code. Keyboard: `ON_DEMAND` while the command bar is open (layer-shell protocol >= 4), falling back to `EXCLUSIVE` on older compositors, back to `NONE` on collapse. |
| GNOME on Wayland (no layer-shell in Mutter) | **XWayland**: when `XDG_SESSION_TYPE=wayland` and `XDG_CURRENT_DESKTOP` contains `GNOME`, set `GDK_BACKEND=x11` as the first line of `main` and run the X11 path. If another Wayland compositor turns out not to support layer-shell (`gtk_layer_is_supported()` false after GTK init), re-exec once with `GDK_BACKEND=x11` (guarded by an env flag against loops). Trade-off accepted: under fractional scaling XWayland renders at 1x and Mutter upscales, so text is softer unless the user enabled Mutter's experimental `xwayland-native-scaling`; and an X11 client cannot see native Wayland full-screen windows (Mutter is believed to stack a focused full-screen window above keep-above windows, unverified). The alternative, a native Wayland centred always-on-top window, is impossible: `xdg_toplevel` cannot set position or keep-above, and it would appear in Alt-Tab. A GNOME Shell extension is the only proper fix and is out of scope. |
| Top bar and panel offsets | Never a literal. The island sits at the top of the monitor's work area (`Monitor::work_area()`, which honours struts): below the GNOME top bar (about 32 px; it also keeps the GNOME clock visible), at y = 0 on KDE's default bottom panel, below a KDE or Sway top bar through layer-shell's exclusive zones. 32 px appears only as a test fixture. |
| Fractional scaling | GTK3 is integer-scaled; on native Wayland it renders at the next integer and the compositor downsamples (sharp enough). Placement uses logical work-area coordinates. Under XWayland see the GNOME row. |
| Reduce motion | First the XDG desktop portal (`org.freedesktop.portal.Settings.ReadOne`, `org.freedesktop.appearance` `reduced-motion`, newer portals only, unverified key name), then `org.gnome.desktop.interface enable-animations` (portal namespace or `gsettings get`), then KDE `kdeglobals` `[KDE] AnimationDurationFactor=0`, then `prefers-reduced-motion`. All OR-ed. |
| High contrast | GNOME `org.gnome.desktop.a11y.interface high-contrast`; KDE has no single flag (colour scheme name containing "HighContrast" counts). Same high-contrast rendering as Windows. |
| Click-through | tao's Linux `set_ignore_cursor_events` is all-or-nothing (an empty 1x1 input region or none, read in tao 0.38), and on Wayland `cursor_position()` returns `(0, 0)`, so a poll cannot work. Decision: set a GDK input shape equal to the island rect, `gdk_window.input_shape_combine_region(cairo::Region)` (the same API tao uses), updated on every state change to the union of the start and end rects of the animation and to the end rect when it settles. Works on X11 (XShape), Wayland and XWayland. Hover and click-away come from DOM events and window blur. |
| No battery (desktops) | `starship-battery` returns no system battery: hide the battery in collapsed and expanded states. (The Mac shows a plug glyph; this follows the brief.) Peripheral batteries (mouse, headset, `scope=Device` in sysfs) must be ignored; whether starship-battery already skips them is unverified, so the adapter filters by reading `/sys/class/power_supply/*/scope`. |
| Autostart | Opt-in in Settings, off by default, via `tauri-plugin-autostart` 2.7 (wraps `auto-launch` 0.6.1: Windows `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` and respects the Task Manager `StartupApproved` override; Linux XDG autostart `.desktop` in `~/.config/autostart`, with the AppImage path resolved; all read in source). |
| Multiple monitors | Same `DisplaySelection` port. "Primary" on X11 = RandR primary; on Wayland GDK often has none, so fall back to the monitor at logical origin, then the first. Layer-shell gets the monitor explicitly with `gtk_layer_set_monitor`. |
| Light/dark, focus, taskbar | As Windows: island always black; non-focusable (`accept_focus(false)`, tao) until the command bar needs keys; `skip_taskbar`; tray icon via libayatana-appindicator (GNOME needs the AppIndicator extension, which Ubuntu ships). |
| WebKitGTK quirks | Transparent background via `background_color` with alpha 0. NVIDIA plus Wayland blank windows: document `WEBKIT_DISABLE_DMABUF_RENDERER=1` as a workaround (common report, unverified here). |

### 1.3 Debug flags (needed by CI)

Accepted by every build, harmless because they force UI state and fake data only:
`--hold <collapsed|expanded|peek-music|peek-ai>`, `--fake-data` (battery 72 % discharging 2:10 left,
a fake track, no network, no keyring, no history file), `--ready-file <path>` (written once the
island has settled, so CI waits on a file instead of a sleep). They prove the shipped binary rather
than a separate demo build.

## 2. Shared design tokens and the spring

### 2.1 Token generator

`cross/scripts/gen-tokens.ts`, plain Node 24 (runs `.ts` natively, checked on this Mac), no
dependencies. It reads Swift source text and writes `cross/src/tokens.json`:

- `motion.roles`: every `MotionRole` case, parsed from the enum, each with `response`,
  `dampingFraction` and the derived `stiffness = (2π/response)²`, `damping = 4π·ζ/response`;
  plus every `static let` in `MotionTuning` (content delay, blur, scaleX, hover and press scale,
  shadow fade, micro duration, reduce-motion duration, chunk, thinking, orb).
- `motion.targets`: `MotionTargets` per role, `band`, `contentDelayRange`.
- `palette`: every `NotchPalette.Level` value as a white alpha, `Accent` HSB converted to sRGB hex
  (and the core colour), the island stroke gradient.
- `layout`: `NotchLayout.Metrics` defaults, `NotchGeometry.fallbackWidth/Height`,
  `IslandGeometry.Style` radii per state, `IslandShape.smoothing`.
- `timing`: `TransientDurations`, Now Playing peek (3.0 s) and paused retract (20.0 s),
  `hoverDwell` default.
- `spacing`, `type`: `null` until `gh-notch/Notch/NotchSpacing.swift` and `NotchType.swift` exist
  (PROGRESS M7 names). The generator treats them as optional sources: when the polish branch is
  merged into `v0.6-cross`, `pnpm tokens` picks them up with no code change and the drift check
  starts enforcing them. The audit at `gh-notch-polish/docs/design/spacing-audit.md` is for humans;
  the generator reads only the Swift it produces.
- `source`: SHA-256 of each Swift file read.

The parser matches a few narrow line shapes and fails loudly: it exits 1 if any `MotionRole` case
has no spec, if a `Level` name is read twice, or if a file it needs is missing. No silent defaults.

Drift check: `node scripts/gen-tokens.ts --check` regenerates in memory and deep-compares with the
committed JSON, printing the differing keys; exit 1 on any difference. A second, independent path
guards the parser itself: the Swift oracle (section 3.1) compiles the real `MotionTuning.swift` and
writes `fixtures/motion.json`; a vitest test asserts that `tokens.json` roles equal those compiled
values. A misparse and a stale JSON both fail.

Proof that the check can fail (rule from past incidents): a vitest test copies `MotionTuning.swift`
to a temp dir with `response: 0.38` changed to `0.39`, runs the generator against it with
`--swift-root <tmp>` and asserts `--check` exits 1.

Frontend use: `src/tokens.ts` imports the JSON and exports typed constants; components never hold
a motion, colour or size literal (same rule as the Mac's `MotionTuning` and `NotchPalette`).
A vitest grep test fails on `ms`/`px`/`rgba(` literals in `src/ui/**` outside an allow-list.

### 2.2 Spring stepper

`cross/src/motion/spring.ts`. Exact closed-form solution of the mass-1 spring SwiftUI uses
(stiffness and damping as above), for under-, critically and over-damped cases, with initial
velocity so a retarget mid-flight keeps velocity like SwiftUI. Frame-rate independent: position at
time t is analytic, so 60, 120 and 144 Hz frames sample the same curve. `IslandGeometry` animates as
one 7-vector (width, height, four radii, shoulder) on one spring, re-normalised at draw time like
`IslandShape` (overshoot can make a radius briefly negative). `island-path.ts` ports
`IslandShape.path` (continuous corners, smoothing 0.6, concave shoulder) to an SVG path string.
The rAF loop runs only while a spring is moving.

Unit test `spring.test.ts`, integrating at 0.2 ms like `SpringResponse.simulate`, against
`fixtures/motion.json` from the Swift oracle. Today's values (`tools/motion-check.sh`, run here):

| Role | Overshoot % | Settle ms |
|---|---|---|
| open | 6.33 | 363.4 |
| close | 0.01 | 200.8 |
| hoverIn | 14.77 | 372.2 |
| hoverOut | 0.63 | 186.6 |
| press | 4.60 | 209.2 |
| widen | 0.30 | 214.2 |
| retract | 6.33 | 420.8 |
| contentIn | 0.00 | 259.8 |
| contentOut | 0.00 | 185.6 |

Assertions: each role within ±0.05 percentage points and ±1 ms of the Swift numbers; each role
inside its `MotionTargets` bounds (open 4-8 % and <= 420 ms, close <= 2 % and <= 260 ms, and the
rest of the table); close settles faster than open; trajectories at 60/120/144 Hz agree to 1e-6;
a retarget at t = 100 ms keeps velocity continuous. Negative control: the same test run on a spec
with `dampingFraction` 0.9 for `open` must report a miss (overshoot below 4 %).

## 3. Feature mapping

### 3.1 Shared fixtures from Swift (the oracle)

The Swift code is the oracle, so expectations cannot be fudged by hand. `cross/oracle/Oracle.swift`
is compiled by `cross/oracle/gen.sh` with `xcrun swiftc -parse-as-library` together with the pure
Swift files (proved here to compile standalone with Command Line Tools):
`ArithmeticEvaluator, CommandParser, SSEParser, ChatStreamDecoder, CommandHistory,
NotchStateMachine, NotchState, NotchEvent, NowPlayingLogic, NowPlayingState, BatterySnapshot,
MotionTuning`. It reads hand-written inputs in `cross/oracle/inputs/*.json` and writes expectations
to `cross/fixtures/*.json`:

| Fixture | Inputs | Consumed by |
|---|---|---|
| `arithmetic.json` | every literal in `ArithmeticEvaluatorTests`, plus `½`, Arabic-Indic digits (Swift `isNumber` accepts them, `Double()` rejects them), `1/3`, `-0`, `1e400`-style overflow, tabs | vitest |
| `commands.json` | every `CommandParserTests` literal plus `help`, grapheme cases (`reverse 🇮🇹é`, combining accents, `count` on emoji), whitespace variants, unpadded base64, `1e15` boundary, NumberFormatter rounding at 6 digits (half-even). `date`/`time`/`now` excluded (clock and locale) | vitest |
| `sse.json` | byte chunks (base64) split inside UTF-8 sequences and between CR and LF, comments, `event:`/`id:`, unterminated last line + `finish()` | cargo test |
| `chat-decoder.json` | `[DONE]`, role-only chunk, empty delta, `finish_reason`, both error shapes, garbage | cargo test |
| `history.json` | op sequences (add, previous with draft, next, reset), cap 50, consecutive duplicates, trimming | cargo test |
| `machine.json` | the full grid: 7 states x 20 events x pinned x resting, about 560 rows, each with `next` and `autoDismissAfter` | vitest |
| `nowplaying.json` | `interpolatedElapsed`, `progress`, `timeLabel`, `marqueeOffset` cases | vitest |
| `battery.json` | `timeDescription` cases | vitest |
| `motion.json` | `SpringResponse.simulate` per role | vitest (section 2.2) |

`cross/oracle/gen.sh --check` regenerates into a temp dir and diffs; exit 1 on drift. It runs on
macOS only (this Mac and a macOS job in CI). This satisfies M10's "the shared command fixtures pass
on Swift and TypeScript": Swift passes by construction and the check proves the fixtures are still
what Swift says.

Ports that must match the fixtures, with the traps the fixtures cover: TS `arithmetic.ts` and
`parser.ts` iterate grapheme clusters with `Intl.Segmenter` (Swift `Character`), accept `\p{N}`
into the digit run and then parse ASCII-only (Swift behaviour), use Swift's whitespace set rather
than JS `trim()` semantics where they differ, and format with
`Intl.NumberFormat('en-US', {maximumFractionDigits: 6, useGrouping: false, roundingMode: 'halfEven'})`.
`unbase64` must reject what Foundation's `Data(base64Encoded:)` rejects (missing padding,
whitespace), which `atob` would accept.

### 3.2 AI bar

- **Local commands**: TypeScript in the webview (`src/command/`), so the live preview needs no IPC
  round trip; nothing leaves the device (same privacy rule as the Mac).
- **Streaming: Rust, with reqwest. Not TS fetch.** Three reasons. CORS: the webview origin is
  `http://tauri.localhost` on Windows and `tauri://localhost` on Linux; Ollama's default allowed
  origins include `tauri://*` but not `http://tauri.localhost` (read in Ollama's
  `envconfig/config.go`), and arbitrary OpenAI-compatible proxies send no CORS headers at all.
  Secrecy: the API key never enters the webview's JS heap. Parity: the Rust `SSEParser` is a
  byte-level port tested on `sse.json`, like the Swift one.
- reqwest 0.13.5 (MIT OR Apache-2.0) with `default-features = false, features = ["native-tls",
  "stream", "json"]`: SChannel on Windows, Security.framework on the Mac host for `cargo test`,
  OpenSSL on Linux (`libssl-dev` at build, `libssl3` at run time). This also keeps the Windows
  cross check green (verified: default `rustls` fails on `aws-lc-sys`). It uses the OS trust store,
  which matters for corporate CAs in front of self-hosted endpoints.
- Flow: `ai_stream(prompt, channel: tauri::ipc::Channel<StreamEvent>) -> streamId`; events
  `delta | done | error`. `ai_cancel(streamId)` aborts the tokio task, which drops the response and
  closes the connection. Same semantics as `OpenAICompatibleDispatcher.stream`: non-SSE content
  type decoded whole and yielded once, `emptyResponse` when nothing arrived, errors mapped to the
  same messages as `AIDispatchError`.
- Endpoint config: `AIEndpoint` port (base URL, model, OpenAI and Ollama presets, trailing-slash
  normalisation), stored in `settings.json` in `app_config_dir`, written atomically (temp file +
  rename).
- **API key**: `keyring` 4.2.0 (MIT OR Apache-2.0) in its default `v1` mode, which picks Windows
  Credential Manager and the Secret Service via zbus. `keyring::Entry::new("company.gh.notch",
  "ai.apiKey")`, `get_password`, `set_password`, `delete_credential` (compile-verified for the
  Windows target and for the Linux target). The frontend can only call `secret_set`, `secret_clear`
  and `secret_status` (present or not); it never reads the key back. When no Secret Service is
  running: recommended behaviour is session-only (key kept in Rust memory, Settings says it will
  not survive a restart). An opt-in "save in a file readable only by me" (0600 in `app_config_dir`)
  is listed as an open decision. Plaintext is never written silently.
- **History, exact Mac rules**, implemented once in Rust (`ghn-core/history.rs`) so the island
  and Settings share one in-memory list: 50 entries, newest first, consecutive duplicates collapsed,
  Up/Down cursor that returns to the draft. Persisted to `history.json` in `app_data_dir` only
  while the toggle is on (default on, as on Mac). Turning it off deletes the file immediately, bumps
  the epoch, drops the in-memory list and emits `history-forgotten`, so every webview clears its
  input state; turning it on again starts empty. Nothing about history ever goes to webview storage
  (incognito webviews, see 1.1). Cargo tests: toggle-off removes the file before the call returns;
  after toggle-off-then-on the old entries never reappear; a stale store with an old epoch does
  not write back.
- UI ports: `AnswerChunkRuns`, thinking sweep, orb, answer peek, Esc semantics (first Esc stops
  the answer, second closes), panel not pinned while an answer streams.

### 3.3 Now Playing

| | Windows | Linux |
|---|---|---|
| API | `GlobalSystemMediaTransportControlsSessionManager` via `windows` 0.62 (the version wry already pulls; features `Media_Control`, `Foundation`, `Storage_Streams`). Async calls use `.join()` (0.62 moved `get()` away; found by the probe). | MPRIS over D-Bus with `zbus` 6.6 (MIT), `default-features = false, features = ["tokio", "proxy"]`, hand-written `org.mpris.MediaPlayer2.Player` proxy. The `mpris` crate is rejected: it uses libdbus (C, pkg-config), which breaks the local Linux check. |
| Discovery | `RequestAsync`, `GetCurrentSession`, `CurrentSessionChanged` | `ListNames` for `org.mpris.MediaPlayer2.*` plus `NameOwnerChanged` |
| Updates | `MediaPropertiesChanged`, `PlaybackInfoChanged`, `TimelinePropertiesChanged` (all compile-verified) | `PropertiesChanged` on the Player interface, `Seeked` signal |
| Position | `TimelineProperties.Position` + `LastUpdatedTime`, then `interpolatedElapsed` | `Position` read on start and on `Seeked` (it emits no change signal), then `interpolatedElapsed` |
| Controls | `TryTogglePlayPauseAsync`, `TrySkipNextAsync`, `TrySkipPreviousAsync`, `TryChangePlaybackPositionAsync(ticks of 100 ns)`, gated on `PlaybackInfo.Controls` | `PlayPause`, `Next`, `Previous`, `SetPosition(trackid, µs)`; relative `Seek` when `mpris:trackid` is missing or `NoTrack`; gated on `CanSeek`/`CanGoNext`/`CanGoPrevious` |
| Artwork | `Thumbnail().OpenReadAsync()`, read bytes with `DataReader` (`Size`, `ContentType` compile-verified) | `mpris:artUrl`: `file://` read with a 4 MB cap; `https://` only if the user enables remote cover art (open decision; policy allows network calls only to the AI endpoint) |
| Several players | the session Windows calls current | Playing first, then the most recently changed (pure function in `ghn-core`, tested) |

Artwork bytes go to the webview through a custom URI scheme (`ghn-art://<sha>`), never as a remote
URL. Accent colour: port of `ArtworkColor` in TS on an `OffscreenCanvas`, cached by
`artworkCacheKey`. Behaviour shared with the Mac: peek on track change (3 s), music as the resting
activity, paused retracts after 20 s, marquee for long titles, scrubber with seek.

### 3.4 Battery, clock, date

- Battery: `starship-battery` 0.12.0, licence ISC (permissive). Windows via `windows-sys`, Linux via
  sysfs, compile-verified for both targets. Map to `BatterySnapshot`: percent from
  `state_of_charge`, charging from `State::Charging`, plugged in = Charging or Full (or Unknown with
  zero energy rate, Linux "not charging" at a charge threshold), minutes from `time_to_empty` /
  `time_to_full`. Two system batteries are combined energy-weighted. Poll every 60 s and on expand
  (the Mac polls every 300 s plus IOKit notifications).
- Clock and date: formatting in the frontend with `Intl.DateTimeFormat`. Rust supplies the locale
  and the 12/24-hour preference, because WebView2 does not see Windows' regional time format:
  Windows `GetLocaleInfoEx(LOCALE_STIMEFORMAT)` contains `H` = 24 h; GNOME
  `org.gnome.desktop.interface clock-format`; KDE `kdeglobals` `[Locale]`/`LC_TIME`. The minute
  tick is a timeout to the next minute boundary, not a 1 s interval.

### 3.5 Licences (crates.io and npm, 2026-12-13)

| Dependency | Version | Licence |
|---|---|---|
| tauri, tauri-build | 2.13.1, 2.8.1 | Apache-2.0 OR MIT |
| tauri-plugin-autostart / single-instance | 2.7.0 / 2.5.5 | Apache-2.0 OR MIT |
| windows | 0.62.x (0.101.0 exists; stay on wry's 0.62 to avoid two copies) | MIT OR Apache-2.0 |
| zbus | 6.6.0 | MIT |
| keyring (+ store crates) | 4.2.0 | MIT OR Apache-2.0 |
| starship-battery | 0.12.0 | ISC |
| reqwest | 0.13.5 | MIT OR Apache-2.0 |
| tokio | 1.54 | MIT |
| libloading | 0.9.1 | ISC |
| gtk (only in `src-tauri`, Linux cfg) | 0.19 | MIT (binds LGPL GTK, which Tauri already needs) |
| x11rb (full-screen check on X11) | current | MIT OR Apache-2.0 (verify at add time) |
| @tauri-apps/api, @tauri-apps/cli | 2.13.0, 2.13.1 | Apache-2.0 OR MIT |
| react | 19.3.1 | MIT |
| vite, vitest | 8.4.2, 5.1.2 | MIT |
| typescript | 7.0.2 | Apache-2.0 |
| @playwright/test | 1.66.0 | Apache-2.0 |

Not used: `gtk-layer-shell` crate (link conflict, section 0), `mpris` crate (libdbus),
`tauri-plugin-positioner` (it positions on monitor bounds; we need work area and taskbar logic),
`tauri-plugin-http` (reqwest directly is simpler), `tauri-specta` (hand-written IPC types plus
shared JSON fixtures instead).

LGPL note: `libgtk-layer-shell` is LGPL-3.0-or-later as a project (its public header is MIT). We do
not link or ship it; we load the user's system copy. GTK and WebKitGTK are LGPL too and every Tauri
Linux app links them dynamically; the AppImage bundles them. `docs/LICENSING-POLICY.md` says "no
GPL code" and "if a dependency is copyleft, it does not go in", which does not address dynamically
loaded LGPL system libraries. Open decision for Ayman. The `.deb` (system packages, nothing
bundled) is clean either way.

Every shipped third-party crate gets a line in `THIRD-PARTY-NOTICES.md` through
`cargo about` or a hand-kept list checked in CI (builder's choice, licence must be permissive).

## 4. Repository layout and local verification

```
cross/
  ARCHITECTURE.md            this file
  package.json               "packageManager": "pnpm@11.10.0", engines node >= 24
  pnpm-lock.yaml
  rust-toolchain.toml        channel stable, targets x86_64-pc-windows-msvc, x86_64-unknown-linux-gnu
  index.html  settings.html
  tsconfig.json  vite.config.ts  vitest.config.ts  playwright.config.ts
  scripts/
    env.sh                   prepends /opt/homebrew/opt/rustup/bin (cargo is not on PATH here)
    gen-tokens.ts            section 2.1
    check-local.sh           every local gate, set -euo pipefail
    ci-green.sh              cross.yml conclusion + artifact count for HEAD via gh
    check-shot.py            pixel sanity of a CI screenshot (python3 -I)
  oracle/
    Oracle.swift  gen.sh  inputs/*.json
  fixtures/                  generated by oracle/gen.sh, committed
  src/
    tokens.json  tokens.ts
    motion/    spring.ts island-path.ts stage.ts (+ tests)
    state/     machine.ts (+ test on machine.json)
    layout/    layout.ts (NotchLayout port, notchless)
    command/   arithmetic.ts parser.ts format.ts (+ tests on fixtures)
    ai/        stream.ts chunk-runs.ts
    nowplaying/ logic.ts artwork-color.ts
    battery/  clock/  a11y.ts
    ipc.ts     typed invoke/listen wrappers
    ipc.mock.ts  mockIPC from @tauri-apps/api/mocks, per-scenario env
    ui/        Island.tsx Collapsed.tsx Expanded.tsx CommandBar.tsx NowPlaying.tsx Settings.tsx
  e2e/
    shots.spec.ts  chrome/{win11,win10,gnome,kde}.html  out/ (git-ignored)
  src-tauri/
    Cargo.toml               [workspace] members ".", "crates/*" and the app package
    build.rs                 tauri_build::build(), skipped under GHN_CROSS_CHECK (below)
    tauri.conf.json  capabilities/default.json  icons/
    src/
      main.rs lib.rs cli.rs tray.rs
      commands/  ai.rs history.rs settings.rs media.rs battery.rs env.rs window.rs
      platform/  mod.rs (trait + stubs) windows.rs linux.rs macos.rs (dev only)
    crates/
      ghn-core/     host-agnostic: sse, chat_decoder, dispatcher, history, settings, secrets,
                    battery, placement, display, player_pick (cargo test on the Mac)
      ghn-windows/  #[cfg(windows)]: gsmtc, taskbar, fullscreen, a11y, dwm, cursor_poll, locale
      ghn-linux/    #[cfg(target_os = "linux")], no GTK: mpris, layer_shell (libloading FFI on
                    *mut c_void), session detection, portal/gsettings/kdeglobals, x11 fullscreen
```

Rule: GTK-typed code (input shape, `gtk_window()`) lives only in `src-tauri/src/platform/linux.rs`,
which is the only Rust that cannot be checked on this Mac. Everything else is either host-agnostic
and tested, or checked for its target.

The cross-check shim in `build.rs` (proved on a probe): when `CARGO_CFG_TARGET_OS=windows`, the
host is not Windows and `GHN_CROSS_CHECK` is set, skip `tauri_build::build()` and instead print
`cargo:rustc-env=TAURI_ENV_TARGET_TRIPLE=<TARGET>`, `cargo:rustc-check-cfg=cfg(desktop)` and
`cargo:rustc-cfg=desktop`. Without the triple, `generate_context!` assumes the macOS host and fails
on `embed_plist`. Real Windows builds never set the variable.

Local gates on this Mac (`scripts/check-local.sh` runs all, in order):

```bash
source scripts/env.sh
pnpm install --frozen-lockfile
pnpm typecheck && pnpm test                                    # vitest
node scripts/gen-tokens.ts --check
oracle/gen.sh --check                                          # swiftc, macOS only
cargo test --manifest-path src-tauri/Cargo.toml --workspace   # host-agnostic Rust + app on macOS
GHN_CROSS_CHECK=1 cargo check --manifest-path src-tauri/Cargo.toml --workspace --target x86_64-pc-windows-msvc
cargo check --manifest-path src-tauri/Cargo.toml -p ghn-core -p ghn-linux --target x86_64-unknown-linux-gnu
```

The Tauri app itself compiles and runs its unit tests on macOS (probe built in 17 s with CLT
only), so `cargo test` of `src-tauri` works here; macOS is a dev host, not a product.

Playwright (`pnpm shots`, Chromium only, after `pkill -f 'chrome.*playwright' || true` when not in
an agent team): the built frontend under `vite preview` with `mockIPC`, at `deviceScaleFactor`
1, 1.25, 1.5, 2, `colorScheme` light and dark, four chrome stand-ins (Windows 11 bottom taskbar,
Windows 10 top taskbar, GNOME top bar 32 px, KDE bottom panel), states collapsed, expanded and
music peek: 96 PNGs in `e2e/out/`. Assertions that can fail: island centred within 1 device pixel,
top edge flush with the stand-in's work-area top, no text container with `scrollWidth >
clientWidth`, island colour exactly `#000` at its centre, hairline width equal to one device
pixel. Fonts are Mac fallbacks (Segoe UI is not on this Mac), so these prove layout and DPI, not
final type rendering; the CI screenshots cover real platforms.

## 5. CI: `.github/workflows/cross.yml`

Triggers: `push` and `pull_request` with `paths: ['cross/**', '.github/workflows/cross.yml']`, plus
`workflow_dispatch`. Concurrency per ref, cancel in progress.

Jobs:

1. `oracle` (macos-15): `cross/oracle/gen.sh --check` and `node scripts/gen-tokens.ts --check`.
   Small; it is the only place Swift runs.
2. `build` matrix `windows-latest`, `ubuntu-22.04`:
   - Ubuntu deps: `libwebkit2gtk-4.1-dev libayatana-appindicator3-dev librsvg2-dev libssl-dev
     libxdo-dev build-essential curl wget file patchelf` (Tauri 2 prerequisites) plus
     `libgtk-layer-shell0` for the run step (runtime only: we dlopen it, nothing links it).
     `ubuntu-22.04` rather than `ubuntu-latest` so AppImage and deb carry a glibc 2.35 baseline;
     if GitHub retires the image, move to `ubuntu-latest` and accept 24.04's baseline.
   - `actions/setup-node` (Node 24), `pnpm/action-setup` (reads `packageManager`),
     `dtolnay/rust-toolchain@stable`, `Swatinem/rust-cache` keyed on `cross/src-tauri`.
   - `pnpm install --frozen-lockfile`, `pnpm typecheck`, `pnpm test`,
     `cargo test --workspace` (now including the real platform crates).
   - `pnpm tauri build`: Windows bundles NSIS `.exe` and MSI (WiX is fetched by the Tauri CLI);
     Linux bundles AppImage and `.deb`. Upload `src-tauri/target/release/bundle/**` as
     `gh-notch-<os>-<sha>`.
   - Screenshot, Ubuntu: `Xvfb :99 -screen 0 1920x1080x24`, `openbox` and `picom --backend xrender`
     (a compositor is required or transparent pixels render black; CI only, nothing shipped), launch
     the built binary with `--hold expanded --fake-data --ready-file /tmp/ready`, wait for the
     file (timeout 60 s), capture with ImageMagick `import -window root`, then
     `scripts/check-shot.py` and upload.
   - Screenshot, Windows: launch the built exe with the same flags, wait for the ready file,
     capture with PowerShell `System.Drawing` `Graphics.CopyFromScreen` over the primary screen,
     check and upload. Assumes the runner's interactive desktop and preinstalled WebView2 runtime
     (believed true for `windows-latest`, verify in M11).
   - `check-shot.py` asserts a black region of the expected width (± 4 px) centred at the top and
     light text pixels inside it; its own self-test feeds an all-black and an all-white image and
     must exit 1 on both.
3. Optional, `continue-on-error`: `sway` headless (`WLR_BACKENDS=headless`) on Ubuntu with
   `grim`, to see the layer-shell path once. Not a gate.

Installers are unsigned. Windows SmartScreen shows "Windows protected your PC" (More info, Run
anyway) for an unsigned NSIS or MSI with no reputation; document it in README next to the Mac's
right-click Open note. Signing costs money and waits on Ayman. AppImage on Ubuntu 24.04 needs
`libfuse2t64` to run; document it.

Blocker before M11 can land: the `gh` token lacks the `workflow` scope (PROGRESS blockers), so
pushing `cross.yml` will be rejected until Ayman runs `gh auth refresh -h github.com -s workflow`.

## 6. Milestones and builder slices

Two builders, **A** and **B**. Each slice is 1-3 hours of Sonnet work, owns the files listed and
touches nothing else. Every acceptance command runs from `cross/` after `source scripts/env.sh`,
with `set -euo pipefail` semantics, and exits 0 only on success.

Order:

```
X0 (A) ─┬─ A1 ─┬─ A2 ── A3 ── A4 ──────── A5 ─┐
        │      │                               ├─ M9 done
        └─ B1 ─┴─ B2 ── B3 ────────── B4 ──────┘
M10:  A6 ── A7 ── A8 ── A9        B5 ── B6 ── B7
M11:  A10 ── A11                  B8 ── B9
```

B2 starts when both A1 (fixtures, for `motion.json`) and B1 (tokens) are merged. B4 needs A2.

### M9: Windows and Linux core

- **X0 (A) Scaffold.** `cross/package.json`, lockfile, `tsconfig`, vite/vitest/playwright configs,
  `rust-toolchain.toml`, `scripts/env.sh`, `scripts/check-local.sh` (skeleton running whatever
  exists), `src-tauri/` workspace with `build.rs` shim, `tauri.conf.json` (identifier
  `company.gh.notch`, bundle targets nsis, msi, appimage, deb), capabilities, icons (from the
  existing app icon), empty `ghn-core`, `ghn-windows`, `ghn-linux`, and `platform/mod.rs` with the
  trait and no-op stubs so A4 and B3 only fill their own files.
  Acceptance: `pnpm install --frozen-lockfile && pnpm test && cargo test --manifest-path src-tauri/Cargo.toml --workspace && GHN_CROSS_CHECK=1 cargo check --manifest-path src-tauri/Cargo.toml --workspace --target x86_64-pc-windows-msvc && cargo check --manifest-path src-tauri/Cargo.toml -p ghn-core -p ghn-linux --target x86_64-unknown-linux-gnu`
- **A1 Oracle and fixtures.** Files: `oracle/**`, `fixtures/**`. Includes `oracle/selftest.sh`,
  which mutates a temp copy of `MotionTuning.swift` and of `CommandParser.swift` and asserts that
  `gen.sh --check` exits 1 for each.
  Acceptance: `oracle/gen.sh --check && oracle/selftest.sh && test "$(ls fixtures/*.json | wc -l)" -ge 9`
- **B1 Token generator and drift check.** Files: `scripts/gen-tokens.ts`, `src/tokens.json`,
  `src/tokens.ts`, `scripts/gen-tokens.test.ts`.
  Acceptance: `node scripts/gen-tokens.ts --check && pnpm vitest run scripts/gen-tokens.test.ts`
- **B2 Spring, island path, content stage.** Files: `src/motion/**`.
  Acceptance: `pnpm vitest run src/motion`
- **A2 State machine and layout ports.** Files: `src/state/**`, `src/layout/**`.
  Acceptance: `pnpm vitest run src/state src/layout`
- **A3 Placement, display selection, battery adapter (pure Rust).** Files:
  `crates/ghn-core/src/{placement,display,battery}.rs`. Placement tests cover 100/125/150/175/200 %,
  two monitors with mixed DPI, taskbar on each edge and auto-hidden, GNOME 32 px top strut, KDE
  bottom panel, negative monitor origins.
  Acceptance: `cargo test --manifest-path src-tauri/Cargo.toml -p ghn-core`
- **B3 Windows island.** Files: `crates/ghn-windows/**`, `src-tauri/src/platform/windows.rs`.
  Taskbar, full-screen hide/show without activation, DWM corners, a11y flags, cursor poll and
  ignore toggle, click-away, focus toggle.
  Acceptance: `GHN_CROSS_CHECK=1 cargo check --manifest-path src-tauri/Cargo.toml --workspace --target x86_64-pc-windows-msvc && cargo test --manifest-path src-tauri/Cargo.toml -p ghn-windows`
  (the crate's pure helpers, such as taskbar-edge maths, are `cfg`-free and tested on the host).
- **A4 Linux island.** Files: `crates/ghn-linux/**`, `src-tauri/src/platform/linux.rs`. Session
  detection and `GDK_BACKEND` switch, layer-shell FFI by `libloading`, input shape, a11y reads,
  X11 full-screen via x11rb.
  Acceptance: `cargo check --manifest-path src-tauri/Cargo.toml -p ghn-linux --target x86_64-unknown-linux-gnu && cargo test --manifest-path src-tauri/Cargo.toml -p ghn-linux`
  (`platform/linux.rs` is first compiled in CI; A4's notes must say so).
- **B4 Island UI shell.** Files: `src/ui/{Island,Collapsed,Expanded}.tsx`, `src/ipc.ts`,
  `src/ipc.mock.ts`, `src/a11y.ts`, `src/clock/**`, `src/battery/**`, `index.html`, `src/main.tsx`.
  Collapsed pill with clock and battery (hidden without battery), hover dwell and click to
  expand, Esc and click-away, reduce motion and high contrast paths, literal-free test.
  Acceptance: `pnpm typecheck && pnpm test && pnpm build`
- **A5 App wiring.** Files: `src-tauri/src/{main,lib,cli,tray}.rs`, `src-tauri/src/commands/{env,window,battery}.rs`.
  Window creation with the builder options in 1.1, placement, events, `--hold`, `--fake-data`,
  `--ready-file`, single instance, tray.
  Acceptance (M9 gate, replaces the PROGRESS line): `scripts/check-local.sh`

### M10: Windows and Linux features

- **A6 AI core in Rust.** Files: `crates/ghn-core/src/{sse,chat_decoder,dispatcher}.rs`,
  `src-tauri/src/commands/ai.rs`. Tests on `sse.json` and `chat-decoder.json`, plus a tokio test
  server that replays `tools/mock-sse.py`'s behaviour: incremental arrival, cancellation closes the
  socket, non-SSE JSON fallback, HTTP errors.
  Acceptance: `cargo test --manifest-path src-tauri/Cargo.toml -p ghn-core sse chat dispatcher`
- **A7 History, settings, secrets.** Files: `crates/ghn-core/src/{history,settings,secrets}.rs`,
  `src-tauri/src/commands/{history,settings}.rs`. Tests on `history.json` plus the three privacy
  tests in 3.2, and a secrets test with the in-memory store and the "no Secret Service" path.
  Acceptance: `cargo test --manifest-path src-tauri/Cargo.toml -p ghn-core history settings secrets`
- **B5 Command bar.** Files: `src/command/**`, `src/ai/**`, `src/ui/CommandBar*.tsx`.
  Acceptance: `pnpm vitest run src/command src/ai && oracle/gen.sh --check` (the M10 "fixtures pass
  on Swift and TypeScript" line).
- **B6 Windows media.** Files: `crates/ghn-windows/src/media.rs`, `src-tauri/src/commands/media.rs`
  (Windows half behind `cfg`).
  Acceptance: `GHN_CROSS_CHECK=1 cargo check --manifest-path src-tauri/Cargo.toml --workspace --target x86_64-pc-windows-msvc`
- **A8 Linux media.** Files: `crates/ghn-linux/src/mpris.rs`, `crates/ghn-core/src/player_pick.rs`.
  Acceptance: `cargo check --manifest-path src-tauri/Cargo.toml -p ghn-linux --target x86_64-unknown-linux-gnu && cargo test --manifest-path src-tauri/Cargo.toml -p ghn-core player_pick`
- **B7 Now Playing UI.** Files: `src/nowplaying/**`, `src/ui/NowPlaying*.tsx`.
  Acceptance: `pnpm vitest run src/nowplaying && pnpm build`
- **A9 Settings window, autostart.** Files: `settings.html`, `src/ui/Settings.tsx`,
  `src/settings/**`, autostart wiring in `src-tauri/src/commands/settings.rs`. Endpoint and
  presets, key (set, clear, status), history toggle, displays, autostart (off by default), remote
  cover art (off by default), Quit.
  Acceptance (M10 gate): `scripts/check-local.sh`

### M11: Cross CI, installers, visual proof

- **A10 Test jobs.** Files: `.github/workflows/cross.yml` (oracle job and the test steps of the
  matrix), `scripts/ci-green.sh`. Needs the `workflow` scope first.
  Acceptance: `scripts/ci-green.sh --jobs oracle,build`
- **A11 Bundles.** Same workflow file, bundle and upload steps (A10 and A11 are the same builder
  so one owner edits the file).
  Acceptance: `scripts/ci-green.sh --artifacts 2` (both OS artifacts present on HEAD's run)
- **B8 Screenshot steps and check.** Files: `scripts/check-shot.py` and its self-test; B8 hands the
  exact YAML steps to A as a patch file `cross/ci/screenshot-steps.yml` that A pastes in (one owner
  per file).
  Acceptance: `python3 -I scripts/check-shot.py --selftest`, then after A applies it
  `scripts/ci-green.sh --artifacts 4` (installers and screenshots for both OSes)
- **B9 Playwright matrix.** Files: `e2e/**`, `playwright.config.ts`.
  Acceptance: `pnpm shots && test "$(ls e2e/out/*.png | wc -l)" -eq 96`

M11 gate: `scripts/ci-green.sh --artifacts 4 && pnpm shots`.

## 7. What was verified, and what was not

Verified on this Mac on 2026-12-13:

- crates.io and npm versions and licences in 3.5.
- `gtk 0.19` + `gtk-layer-shell 0.8` resolution fails on `links = "gtk-3"`.
- Windows target `cargo check` passes for: Tauri 2.13 window builder with `decorations(false)`,
  `transparent(true)`, `always_on_top`, `skip_taskbar`, `focused(false)`, `focusable(false)`,
  `shadow(false)`, `visible_on_all_workspaces`, `set_ignore_cursor_events`, `cursor_position`,
  monitor `work_area`/`scale_factor`, `hwnd()` (with the build.rs shim); GSMTC manager, session,
  properties, timeline, playback info, controls, change events, thumbnail stream; Win32
  `SHQueryUserNotificationState`, `SPI_GETCLIENTAREAANIMATION`, `SPI_GETHIGHCONTRAST`,
  `SHAppBarMessage`, `DwmSetWindowAttribute`, `GetDpiForMonitor`, `GetCursorPos`; WinRT
  `UISettings::AnimationsEnabled`; `keyring` 4.2 `Entry`; `starship-battery`; reqwest with
  `native-tls`.
- Windows target fails with reqwest default TLS (`aws-lc-sys` needs `windows.h`) and with an
  unshimmed `tauri_build` (`llvm-rc` missing).
- Linux target `cargo check` passes for zbus 6 MPRIS proxy, `keyring`, `starship-battery`,
  `libloading`; fails for anything pulling `glib-sys` (pkg-config cross).
- Tauri source reads: tao's `WS_EX_NOACTIVATE` for non-focusable, PMv2 at startup, Linux ignore
  events = whole-window input shape, Wayland `cursor_position` = `(0, 0)`, `hide()` when not
  visible at creation; `incognito`, `general_autofill_enabled`, `ipc::Channel` exist.
- `gtk-layer-shell.h` doc comments (init before realize, `ON_DEMAND` needs protocol >= 4); project
  README states LGPL-3.0-or-later, Mutter unsupported.
- Ollama default allowed origins (no `http://tauri.localhost`).
- The pure Swift files compile standalone with CLT into an oracle; `tools/motion-check.sh` numbers.

Not verified (each slice must confirm and note the result in PROGRESS):

- Layer-shell init on a Tauri-created window before wry realizes it (A4, in the optional sway job).
- Re-show after hide without activation on Windows (B3, on the CI runner).
- Mutter stacking of a keep-above XWayland window under a native full-screen window.
- Portal `reduced-motion` key name; WebKitGTK mapping `prefers-reduced-motion` to GTK settings.
- starship-battery skipping peripheral batteries.
- WebView2 runtime and an interactive desktop on `windows-latest`; `ubuntu-22.04` availability.
- Whether WebView2 honours "Animation effects" for `prefers-reduced-motion` (we read it natively
  anyway).
- `x11rb` licence at add time.

## 8. Open decisions for Ayman

1. **GNOME path**: XWayland fallback (recommended: works today, softer text under fractional
   scaling) or a native Wayland window that GNOME will place and list like a normal app.
2. **LGPL system libraries**: allow loading the system `libgtk-layer-shell` and shipping LGPL GTK
   and WebKitGTK inside the AppImage (a one-line policy amendment), or ship only the `.deb` on
   Linux.
3. **API key without a Secret Service**: session-only (recommended) or an opt-in 0600 file.
4. **Remote cover art on Linux** (Spotify gives `https://` URLs): off by default with a toggle
   (recommended), since the policy allows network calls only to the user's endpoint.
5. **Collapsed look**: time and battery inside the black pill (recommended, readable on any title
   bar) or the Mac's floating flanks.
6. **`workflow` scope** for the `gh` token, needed before `cross.yml` can be pushed (blocks M11).

### 8.1 Decisions taken overnight (2026-12-13, orchestrator, reversible)

Ayman was away; these follow the recommended or most private option and are easy to revert.
- GNOME: XWayland fallback (`GDK_BACKEND=x11`) so the island can be placed; softer text under
  fractional scaling is the accepted cost. Native layer-shell on KDE, Sway, Hyprland, wlroots.
- LGPL system libraries: allowed by dynamic linking or runtime loading only (`libgtk-layer-shell`
  through `libloading`; GTK and WebKitGTK are inherent to Tauri on Linux). Both deb and AppImage are
  built as CI artifacts; AppImage-bundled LGPL libraries get entries in THIRD-PARTY-NOTICES.
  Nothing is published tonight.
- API key with no Secret Service running: session-only in memory, never written to disk; Settings
  says why the key is not remembered.
- Remote cover art (MPRIS http(s) art URLs): off by default, a Settings toggle turns it on. Local
  art (file:// and GSMTC thumbnails) is always shown.
- Windows and Linux draw time and battery inside the collapsed pill; there is no menu bar to sit in.
- The gh token has the `workflow` scope since 2026-12-13, so `cross.yml` can be pushed.
- Rust lives at `$(brew --prefix rustup)/bin` (keg-only); `scripts/env.sh` puts it on PATH.
