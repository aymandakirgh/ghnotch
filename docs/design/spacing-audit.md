# Spacing and type audit (M7, M8)

Audit of the v0.6-polish worktree on 2026-12-13. Evidence: the held snapshots in
`../gh-notch/build/snapshots/held/` (2x, 1096 or 1098 px wide, island pixels from the `.rgba`
sidecars) and the 1x demo crops in `~/Desktop/gh-notch-v0.5/screenshots/`. All pixel figures are
2x pixels with the point value in brackets. The island's left edge in the expanded snapshots is
x=168 px (84 pt), its right edge x=927 px, so 380 pt wide. The notch band on this Mac is 33.5 pt
(67 px) and the notch is 185 pt wide: both were sampled live (`auxiliaryTopLeftArea` ends at
762.5, `auxiliaryTopRightArea` starts at 947.5 on a 1710 x 1107 pt screen, Mac17,4, 15 in panel
in a scaled mode), so 185 is a real sample that happens to equal `NotchGeometry.fallbackWidth`.

## Goal, order of work, acceptance

**Goal.** Every surface of the island sits on one small set of spacing and type tokens, the
defects below are gone, and two gates prove it on every Mac variant.

**Files to touch.**
New: `gh-notch/Notch/NotchSpacing.swift`, `gh-notch/Notch/NotchType.swift`,
`gh-notch/Notch/LayoutProbe.swift` (modifier, no-op in release), `gh-notch/Notch/ScreenSampler.swift`,
`gh-notch/Debug/FakeDisplay.swift`, `gh-notch/Debug/DebugOverrides.swift`, `tools/layout-gate.sh`,
`tools/layout-check.py`, `tools/lib/snapshot_io.py`, `tools/layout-spec.json`,
`tools/layout-check-selftest.sh`, `tools/variant-gate.sh`, `tools/variants.json`,
`gh-notchTests/NotchSpacingTests.swift`.
Edited: `Notch/NotchView.swift`, `Notch/NotchView+Transient.swift`, `Notch/NotchLayout.swift`,
`Notch/NotchGeometry.swift`, `Notch/PanelManager.swift`, `Notch/NotchPanel.swift`,
`Features/NowPlaying/{MarqueeText,NowPlayingSectionView,NowPlayingIslandViews}.swift`,
`Features/CommandBar/{CommandBarView,StreamingAnswerView,AIIslandViews,ThinkingViews,AnswerChunkRuns}.swift`,
`Features/Calendar/CalendarView.swift`, `Features/Shelf/ShelfView.swift`,
`Features/Battery/BatteryView.swift`, `Features/Clock/{ClockView,ClockModel}.swift`,
`Debug/SnapshotRecorder.swift`, `Debug/DemoDriver.swift`, `Debug/DemoNowPlayingSource.swift`,
`tools/snapshot.sh`, `DEVELOPMENT.md`.

**Steps, in order.**
1. Add `LayoutProbe` and the probes listed in section 6, with no visual change. Add
   `tools/layout-check.py`, `tools/layout-spec.json`, `tools/layout-gate.sh` and the self-test.
2. Run `tools/layout-gate.sh` on the unchanged build. It must FAIL with the rules listed in 6.5.
   Save the output to `docs/design/layout-gate-before.txt` and commit it ("gate red").
3. Add `NotchSpacing` and `NotchType` (sections 1.1 and 1.2) and the text-box trim modifier.
4. Fix the defects in the order of the table in section 2, one commit per row or per file.
   Rebuild and rerun `tools/layout-gate.sh` after each.
5. Run the mutation check in 6.6, then the existing gates.
6. M8: `ScreenSampler` + `--fake-display`, `--dump-geometry`, `--a11y`, `--fake-now`,
   `--fake-battery`, `--fake-calendar`, `--demo-track` (section 5), then `tools/variant-gate.sh`.

**Acceptance (M7).**
`tools/typecheck.sh && tools/typecheck-tests.sh && tools/motion-gate.sh && tools/visual-gate.sh && tools/layout-gate.sh`
exits 0; `docs/design/layout-gate-before.txt` exists and shows FAIL lines for L1, L2, L3, L4, L7
and L8; `tools/layout-check-selftest.sh` exits 0; `grep -rnE "\.padding\([0-9]|spacing: [1-9]|\.font\(\.system\(size" gh-notch/Notch gh-notch/Features`
prints nothing (every literal moved into the tokens; the grep is the proof).

**Acceptance (M8).** `tools/variant-gate.sh` exits 0 and prints one line per variant with the
number of snapshots and measurements it inspected, none of them zero.

## 1. Tokens

### 1.1 NotchSpacing (points, 4 pt grid)

A scale of six values and the roles that use them. Views name the role, never the scale step,
so a role can move without touching the others.

| Scale | Value | Why this value |
|---|---|---|
| `xxs` | 2 | The only sub-grid step: two lines of one block (title over artist) read as one unit. |
| `xs` | 4 | Rows of one list and a bar to its own labels: close enough to read as one object. |
| `s` | 8 | Icon to its label and a header to its content: one grid step above `xs` keeps the hierarchy. |
| `m` | 12 | Distance from any content edge to a divider or to an island edge in the small islands. |
| `l` | 16 | Panel side inset: with the 22 pt bottom radius it leaves 6 pt, the radius of an inner control. |
| `xl` | 24 | Panel bottom, measured to the last baseline: bottom margins need more than the sides to look equal. |

| Role | = | Used by |
|---|---|---|
| `panelSide` | `l` 16 | expanded content column, left and right |
| `panelTop` | `m` 12 | notch band bottom to the command field top (the band already gives 33.5 pt of black above) |
| `panelBottom` | `xl` 24 | last baseline of the status row to the island bottom |
| `section` | `m` 12 | section content edge (box edge, last baseline) to a divider, and divider to the next first ink |
| `header` | `s` 8 | section header baseline to the first ink or box of its content |
| `row` | `xs` 4 | calendar rows, scrubber bar to its time labels, field to its result row uses `s` |
| `line` | `xxs` 2 | title to artist, peek title to subtitle |
| `inline` | `s` 8 | icon to label, field icon to text, art tile to text in the peek, chip to time in the flank |
| `group` | `m` 12 | art to text block in the Now Playing card, battery group to the gear |
| `controlH` | `m` 12 | command field horizontal padding (field becomes 32 pt tall with `s` vertical) |
| `controlV` | `s` 8 | command field vertical padding |
| `iconColumn` | 16 | fixed width of the field icon and of the answer badge, so the two columns line up |
| `flankGap` | `m` 12 | ink of time and battery to the island edge, in every state that shows the flanks |
| `islandInset` | `m` 12 | wing content (art tile, bars, orb, glyph) and peek row content to the island side and bottom |

`iconColumn` is a size, not a gap; it lives here because it sets column alignment.
`NotchSpacingTests` asserts every value except `line` is a multiple of 4.

### 1.2 NotchType

Eight text roles. Each role is one `Font` plus the `NSFont` with the same metrics, so the
trim modifier and `PeekTextMeasure` use the numbers SwiftUI draws with. Tracking is 0 for every
role except the section header (SF already tracks by optical size). No role ever uses
`minimumScaleFactor`.

| Role | Size | Weight | Design | Mono digits | Other | Used by |
|---|---|---|---|---|---|---|
| `display` | 28 | semibold | rounded | yes | day period drawn in `caption` (see 3.4) | expanded clock |
| `menuBar` | `NSFont.menuBarFont(ofSize: 0).pointSize` (13 here) | regular | default | yes | | collapsed time, chip, collapsed and expanded battery % |
| `title` | 14 | semibold | default | no | | Now Playing card title |
| `body` | 13 | regular | default | no | `lineSpacing(3)` when multi-line (pitch about 18.3) | field input, streamed answer |
| `callout` | 12 | regular | default | no | | card artist, calendar titles, empty states, local result, Thinking |
| `label` | 11 | semibold | default | no | section header adds `.textCase(.uppercase)` and `tracking(0.5)` | TODAY, SHELF, peek title |
| `caption` | 11 | medium | default | yes | | date line, calendar time column, hint chips, shelf names |
| `micro` | 10 | regular | default | yes | the floor: nothing smaller (shelf sizes move up from 9) | scrubber times, calendar relative, source app, peek subtitle, shelf sizes |

Symbols are sized by the same scale: `small` 11 (copy, stop, trash, remove), `regular` 13
(field icon, gear, collapsed battery glyph), `prominent` 16 (expanded battery glyph,
previous and next), `primary` 22 (play and pause).

Metrics measured on this Mac with `NSFont` (needed by the trim): 13 regular ascender 12.57,
descender 2.74, cap 9.16; 12 regular 11.60 / 2.53 / 8.46; 11 semibold 10.63 / 2.32 / 7.75;
10 regular 9.67 / 2.11 / 7.05; 28 semibold 27.07 / 5.91 / 19.73. Compute them at runtime, never
copy these numbers into code.

**Text-box trim.** `NotchType.Role` exposes `capTrim = ascender - capHeight` and
`descent = -descender`. A modifier `.textBoxTrim(role, top: Bool, bottom: Bool)` applies
`.padding(.top, -capTrim)` and `.padding(.bottom, -descent)`. Apply it only to text that borders
a section edge or the island edge: the section headers (top), the first and last text of each
section, the clock (top), the date (bottom). Then every spacing token is an ink-to-ink distance
(cap top or baseline), which is what the eye and the gate both measure. Without it the 28 pt
clock carries 6.5 pt of invisible leading above its caps and the 11 pt header 2.9 pt.

**Baseline alignment.**
- Status row: `HStack(alignment: .firstTextBaseline)`: clock digits, battery %, and the gear
  (gear gets `.alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + menuBar.capHeight / 2 }`
  so its centre sits on the % cap centre).
- Answer row: badge, first answer line and the action buttons share `.firstTextBaseline`.
- Calendar row: time, title, relative share `.firstTextBaseline` (today `.center`, line 65).
- Shelf header and the thinking row: label and its trailing icon on `.firstTextBaseline`.
- Collapsed bar: time, chip and battery % sit on one baseline across the notch (same role, same rule 3.1).

## 2. Defects, ranked by how visible they are

Flagged by Ayman: rows 1 (marquee), 3, 4, 5, 6, 9, 10. Evidence is pixel measurement unless the row
says "code" or "probe".

| # | View, file:line | What is wrong (evidence) | Target |
|---|---|---|---|
| 1 | Now Playing card, `MarqueeText.swift:31` and `:34`, `NowPlayingSectionView.swift:28` | A title wider than the column widens the whole panel content. With "The Long Way Back to the Harbour Lights" the content spans x=189..909 px on an island 169..928, so the side insets are 10 pt and 9.5 pt; without music they are 16 and 16 (`open/008`: 200..895 on 168..927). The marquee never runs because the container grew to the text. Cause: `.frame(maxWidth: .infinity)` with no `minWidth` adopts the width of the `.fixedSize()` line (line 48). | Both frames become `.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)`. Insets `panelSide` 16 with any title; the title marquees. Same fix protects the peek row (line 58 of `NowPlayingIslandViews.swift`). |
| 2 | Clock, `ClockModel.swift:51` (code, verified with a Foundation probe) | Template `HHmm` forces 24 h: en_US shows "19:26" while the agenda (`CalendarFormatting.swift:40`, `jmm`) shows "7:26 PM" on the same screen. | Template `jmm` for `timeText`. Widths change, see 3.4 and row 11. |
| 3 | Status row, `NotchView.swift:235`, `:270` | Bottom row placement. Measured: date descender ink 17 pt and baseline 19.5 pt above the island bottom, side ink 16 pt, so the bottom is not literally closer than the side. What reads as tight: 49.5 pt of black above the first control against 19.5 pt below the last baseline, and the bottom margin barely above the side inset. The right cluster floats: "44%" baseline at y=649 px (324.5) against the clock baseline at 646 px (323), 1.5 pt apart, because the row aligns `.center`. | `panelTop` 12, `panelBottom` 24 to the date baseline (trimmed), row `.firstTextBaseline`; battery % baseline equals clock baseline within 0.5 pt; gear centre on the % cap centre within 1 pt. |
| 4 | Section headers and dividers, `NotchView.swift:227`, `CalendarView.swift:33`, `ShelfView.swift:13` | Uneven rhythm. Divider to TODAY cap top 14.5 pt; TODAY baseline to the next text cap 11 pt; SHELF baseline to the drop box 8.5 pt; last text baseline to divider 15 pt; drop box to divider 12.5 pt; divider to the clock caps 18.5 pt; divider to the art tile 12 pt. Spread 8.5 to 18.5 for what should be two values. | With the trim: divider to first ink `section` 12, header baseline to content `header` 8, last baseline or box bottom to divider `section` 12, all within 1 pt. |
| 5 | AI answer row, `CommandBarView.swift:119-134` | Two unrelated columns. Badge ink at x=202 px (101 pt) while the field icon is at 223 px (111.5); answer text starts at 239 px (119.5) while the field text starts at 267 px (133.5). The badge floats 4 pt above the first baseline (ink 91.5..98.5 pt, baseline about 102.5). Copy (89..102.5 pt) and stop (110.5..122.5 pt) stack vertically at the right, copy starting 4 pt above the text caps. | `HStack(alignment: .firstTextBaseline, spacing: inline)` with `.padding(.leading, controlH)`: badge in a `iconColumn` frame centred under the field icon, text starting at the field text x (both within 1 pt). Actions become one horizontal pair at the trailing edge, stop left of copy (copy never moves when stop leaves), each a 20 x 20 hit frame, spacing `xs`, on the first baseline. |
| 6 | Streamed answer, `StreamingAnswerView.swift:28-42` | The scroll window cuts a scrolled-off line: a 1 px row of glyph remnants at y=175 px (87.5 pt), x=274..532, right under the field (`ai_streaming/007`). | When the content is taller than the window, mask the top `s` 8 pt with a fade (same shape as `MarqueeText.edgeFade`). Gate: no ink row thinner than 3 px touching the window's top edge. |
| 7 | Hover and generic peek, `NotchLayout.swift:97`, `NotchView+Transient.swift:32-35` | The generic peek (the demo's `hover_in`, and the shape the v0.6 HUDs will use) hides time and battery: no ink in the band outside the 400 pt island. Its placeholder glyph is bottom-aligned with no inset: ink 28.5..39 pt, so it starts 5 pt inside the notch band (behind the camera housing on hardware) and ends 2 pt above the island bottom. | `flankShift` returns the wing extent for `.peek` and `.hud` too, `widestFlankShift` covers `peekWingWidth` (panel envelope grows to 649 pt, the strip stays click-through). Glyph moves to the right wing, centred on the band, `islandInset` from the side. |
| 8 | Activity wings, `NowPlayingIslandViews.swift:15`, `:23`, `:30`, `AIIslandViews.swift:58` | Three different wing insets: art 11.5 pt, bars 13.5 pt (`inset + 2`), orb 14.5 pt (inset 16 on a glowing frame). | All wing content `islandInset` 12 to the island side, measured on ink (orb on its core circle), vertically centred on the band (already true: art and orb centre 16.75 pt, band centre 16.75). |
| 9 | Peek row, `NotchLayout.swift:34-44`, `NowPlayingIslandViews.swift:44-61`, `AIIslandViews.swift:82-103` | Insets disagree: art 15 pt from the left, text 16 pt from the right, but only 9 pt from the bottom (`np_track/020`). Title and subtitle lines 1 pt apart. | Row: band bottom to art top `s` 8, art 28, art bottom to island bottom `islandInset` 12 (`peekRowHeight` 48); left `islandInset` 12; art to text `inline` 8; right at least 12; lines `line` 2; text block centred on the art. |
| 10 | Now Playing card rhythm, `NowPlayingSectionView.swift:12-31`, `:70`, `:90`, `:120`, `:148`, `:166` | Art bottom to scrubber bar 17 pt; bar to time label caps 12.5 pt; label baseline to transport glyphs 20.5 pt; glyphs to divider 17.5 pt; art 68 pt off grid; art to text 15 pt. The time labels belong to the bar but sit nearer the controls' empty space. | Art 64; art to text `group` 12; title, artist `line` 2, source app `xs` 4 above; art row to bar 12; bar to label caps 5 (bar centred in its 14 pt hit frame, label frame directly below, trimmed top); transport frames 44 x 24, spacing 24, glyphs `prominent` and `primary`; label baseline to transport frame `s` 8; transport frame to divider `section` 12. |
| 11 | Collapsed left flank, `NotchView.swift:95-107` (code plus measured widths) | Once row 2 lands, en_US needs chip icon + "1h 45m" (64 pt) + 8 + "12:59 PM" (59 pt) = 131 pt in a 112 pt slot (`sideWidth` 124 minus the gap). The group overflows leftwards past its hit frame. | `ViewThatFits(in: .horizontal) { chip + time; time }`: the chip drops first, the time never truncates. |
| 12 | Collapsed bar, `NotchView.swift:100`, `:143`, `:146-155` | Frame gap 10 gives ink gaps of 11 to 12.5 pt across states (collapsed 11 / 11.5, np_start 11.5 / 12, np_track 12 / 12.5, ai_peek 11 / 12). Digit caps span 12.0..22.5 pt in a 33.5 pt band: cap centre 0.5 pt below the band centre. SF Rounded medium beside a menu bar set in SF regular. | Ink gap `flankGap` 12 to 13 pt, left and right within 1 pt, in every state; caps centred on the band within 0.5 pt (rule 3.1); font `menuBar` (decision D1). |
| 13 | Notchless displays, `NotchGeometry.swift:30`, `:76` (code; no notchless snapshot exists yet) | Band height falls back to 32 pt while a notchless menu bar is 24 pt, so the time sits 4 pt below the system menu text and the strip hangs 8 pt into the desktop. | Height from `screen.frame.maxY - screen.visibleFrame.maxY` when positive, else 24. Gate in the notchless variants. |
| 14 | Small things | Calendar rows align `.center` across 11, 12 and 10 pt text (`CalendarView.swift:65`); shelf size at 9 pt (`ShelfView.swift:103`); a peek with an empty artist keeps an empty second line so the title is not centred on the art (`NowPlayingIslandViews.swift:52`); hint chips padding 8 / 4 is fine and stays. | `.firstTextBaseline`; `micro`; omit the empty line. |
| 15 | Clock digits, `ClockView.swift:9` (accepted) | The 28 pt "1" starts 2.5 pt right of the date below it (ink 206 vs 201 px) because monospaced digits centre narrow glyphs in a wide advance. | No fix: it depends on the first digit. The gate measures the column on the date line, not on the clock. |

Settings (`SettingsView.swift`) is a system `Form` at a fixed 460 x 400 and the UI strings are
English only (no `.lproj`), so locale changes do not reach it. No defect recorded there.

## 3. The collapsed bar

### 3.1 Vertical alignment with the menu bar text
- The band height is the menu bar height of that screen: `safeAreaInsets.top` on a notched
  display (33.5 pt here, and `frame.maxY - visibleFrame.maxY` agrees), the same subtraction on a
  notchless one (row 13).
- Time, chip and battery % use `menuBar`, the font the system draws menu bar items with.
- Place the caps, not the line box: baseline y = `roundToPixel((band + capHeight) / 2)` from the
  band top, where `roundToPixel` rounds to 0.5 pt at 2x and 1 pt at 1x. For 33.5 pt and 13 pt
  this is 21.5 (caps 12.3..21.5). Implement with `.frame(height: band, alignment: .top)` and a top
  padding of `baseline - ascender`; no `.center`, which centres the line box and drops caps 0.3
  to 0.5 pt low.
- The battery glyph centres on the % cap centre.
- Unverified against the system: snapshots draw only our own views. Once the terminal has Screen
  Recording, `screencapture -R` the menu bar with the system clock shown and compare digit caps;
  if the system differs, match the system within 0.5 pt and record the offset in `NotchType`.

### 3.2 Gap to the notch
- `flankGap` 12 pt of ink to the island edge on both sides, the same for every notch width:
  the gap is about the hardware edge, so it does not scale with the notch.
- The frame padding is 12 and the gate accepts ink in 12..13 pt (digit side bearings), with left
  and right within 1 pt of each other.
- Under a music, answer, peek or HUD island the flanks move out by the wing extent, so the
  ink gap to that island is still 12..13 pt (defect row 7).
- `sideWidth` stays 124. The overflow rule in row 11 keeps content inside it.

### 3.3 Notchless and external displays
- Built-in notchless and external: `hasNotch == false`, band = the sampled menu bar height
  (24 pt typical), virtual notch width 185 (`fallbackWidth`).
- With `blendCollapsed` on (the default) the 185 pt gap is invisible and time and battery sit
  209 pt apart around nothing. Recommendation (decision D2): on notchless displays draw the
  collapsed pill whatever the setting, so the hover target is visible. Cost: a black pill in the
  middle of a light menu bar.
- 1x externals: every token is an integer so the content stays on whole pixels. The band height
  is whatever the system reports.
- Each panel samples its own screen (`PanelManager.rebuild`), so mixed setups need nothing new.

### 3.4 12 h and 24 h widths
Measured with `NSFont` and monospaced digits (`menuBar` 13 / `display` 28):

| String | menuBar | display |
|---|---|---|
| 23:59 | 36.2 | 80.0 (19:26) |
| 9:59 PM | 51.2 | 109.4 (7:26 PM) |
| 12:59 PM | 59.3 | 127.4 |
| 午後12:59 (ja_JP, 12 h) | 62.0 | 133.4 |

- Every changing number uses monospaced digits, so a tick never changes width within one
  digit count.
- The time is trailing-anchored in the left flank and the battery leading-anchored in the right
  one. "9:59" to "10:00" and "99%" to "100%" grow away from the notch, so the gap never moves.
- In the expanded clock the day period ("PM", "午後") is a separate run drawn in `caption`
  on the same baseline, gap `xxs`. Use `Date.FormatStyle(...).attributed` and style the
  `.amPM` field; the period sits on whichever side the locale puts it.

## 4. Long and localized text

| Text | Line limit | Overflow | Scale factor | Notes |
|---|---|---|---|---|
| Track title, card and peek | 1 | marquee with edge fade | never | the only marquees; fix row 1 first or they never trigger |
| Artist, card and peek | 1 | marquee | never | an empty artist removes the line |
| Answer first line in the peek | 1 | tail truncation | never | the peek width hugs it up to `peekMaxWidth` 300 |
| Streamed answer | none | scrolls past 168 pt, top fade 8 pt | never | `body` with `lineSpacing(3)` |
| Local result | 2 | tail | never | |
| Calendar event title | 1 | tail | never | time column fixed at 58 pt holds "12:59 PM" (48 pt at 11) |
| Calendar relative | 1 | none needed | never | strings are English and short |
| Date line (`EEEEdMMMM`) | 1 | tail | never | widest measured: de_DE "Donnerstag, 30. September" 148.5 pt at 11 medium, against about 230 pt free |
| Shelf file name | 1 | middle truncation | never | keeps the extension |
| Collapsed time | 1 | never truncates | never | the chip drops first (row 11) |
| Section headers, hints | 1 | none | never | English only; if localized later, tail |

- Measured date lines at 11 pt medium: en_US 144.5, de_DE 135.8 to 148.5, it_IT 128.8
  ("mercoledì 30 settembre", lower case is correct Italian), ja_JP 79.3 ("9月30日 水曜日").
- No `minimumScaleFactor` anywhere. A shrunk line breaks the baseline rhythm and the
  monospaced widths the flanks depend on.
- Marquees never apply to dates, times, numbers or anything in the collapsed bar.

## 5. Variant matrix (M8) and how to produce it

### 5.1 Locale and clock from the command line
Verified on this Mac with a compiled Foundation probe:

| Wanted | Argument | Result |
|---|---|---|
| Locale | `-AppleLocale it_IT` | works (argument domain) |
| Language for day periods | `-AppleLanguages "(ja)"` | works; set it with the locale, the app has no `.lproj` so UI strings stay English |
| Force 12 h | `-AppleLocale "en_US@hours=h12"` | works: "7:26 PM"; ja_JP gives "午後7:26" |
| Force 24 h | `-AppleLocale "en_US@hours=h23"` | works: "19:26" |
| `-AppleICUForce12HourTime YES` / `-AppleICUForce24HourTime YES` | | **ignored** from the argument domain: en_US stayed 12 h, it_IT stayed 24 h. Do not use. |

Settings keys are plain user defaults, so `-display.blendCollapsed NO` and
`-display.notchWidthOverride 240` work the same way. The DEBUG bundle id
`company.gh.notch.dev` keeps them away from a released install.

### 5.2 Accessibility
- What the app reads: `@Environment(\.accessibilityReduceMotion)` in `NotchView`,
  `NowPlayingSectionView`, `NowPlayingControls`, `PressSpringBody`, `StreamingAnswerView`,
  `AIOrbView`, `ThinkingBorder`, `ThinkingLabel`; and
  `NotchViewModel.reduceMotionProvider` (`NotchViewModel.swift:87`), which reads
  `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`.
- Nothing reads Increase Contrast today.
- `-reduceMotion` does not exist. DEBUG flag `--a11y reduce-motion,increase-contrast,reduce-transparency`
  is parsed in `Debug/DebugOverrides.swift`. In `PanelManager.rebuild` (DEBUG only) it sets
  `viewModel.reduceMotionProvider = { true }` and wraps the root view in
  `.environment(\._accessibilityReduceMotion, true)`, `.environment(\._colorSchemeContrast, .increased)`,
  `.environment(\._accessibilityReduceTransparency, true)`.
- Those underscored setters are public in the pinned SDK's `SwiftUICore` interface
  (MacOSX26.5, checked) and the plain names are get-only, so DEBUG is the only place they may
  appear.
- Never flip the real system setting from a script: that changes Ayman's Mac.

### 5.3 `--fake-display <preset>` (DEBUG)
- New `Notch/ScreenSampler.swift` (compiled in release):
  ```swift
  enum ScreenSampler {
      static func sample(_ screen: NSScreen) -> (geometry: NotchGeometry, frame: CGRect) {
          #if DEBUG
          if let preset = FakeDisplay.requested { return preset.resolve(anchoredTo: screen) }
          #endif
          return (.sample(screen), screen.frame)
      }
  }
  ```
- `PanelManager.swift:148` and `NotchPanel.swift:101` call it instead of `.sample(screen)` plus
  `screen.frame`. Release runs the same two expressions it runs today.
- `Debug/FakeDisplay.swift` holds the presets. `resolve` builds a screen frame of the preset size
  whose top centre is the real screen's top centre, and a `NotchGeometry` through the existing
  memberwise init: `hasNotch`, a top-centred `collapsedFrame` of the preset notch size (or 185 x
  menu bar height when notchless), `notchHeight`.
- The panel then sits where it always does, and `--snapshot` renders it at the preset's metrics.
- `SnapshotRecorder` writes `"fakeDisplay": "<id>"` into the sidecar. For presets with
  `scale: 1` it takes the existing `ImageRenderer` path (`--snapshot-renderer`) with
  `renderer.scale = 1` instead of the hardcoded 2.
- `--dump-geometry` (DEBUG) prints, per `NSScreen`, `frame`, `visibleFrame`,
  `safeAreaInsets.top`, both auxiliary areas, `backingScaleFactor`, `localizedName` and the
  resulting `NotchGeometry` as JSON, then quits. Presets are filled from it, never from memory.

| Preset | Screen (pt) | Notch (pt) | Band | Scale | Status |
|---|---|---|---|---|---|
| `mba15-morespace` | 1710 x 1107 | 185 x 33.5 | 33.5 | 2 | sampled on this Mac |
| `mba15-default` | 1440 x 932 | derived | derived | 2 | provisional: sample by switching the display mode on this Mac |
| `mba15-larger` | 1280 x 832 | derived | derived | 2 | provisional, same |
| `mbp14` | 1512 x 982 | unknown | unknown | 2 | needs `--dump-geometry` on a 14 in |
| `mbp16` | 1728 x 1117 | unknown | unknown | 2 | needs `--dump-geometry` on a 16 in |
| `notchless-builtin` | 1440 x 900 | none | 24 | 2 | provisional |
| `external-4k` | 1920 x 1080 | none | 24 | 2 | provisional |
| `external-4k-scaled` | 2560 x 1440 | none | 24 | 2 | provisional |
| `external-1080p` | 1920 x 1080 | none | 24 | 1 | provisional |

- Derivation for scaled modes of one panel: the notch is fixed in panel pixels, so
  `notch_pt(mode) = notch_pt(sampled) x looksLikeWidth(mode) / looksLikeWidth(sampled)`.
  From the sample, 1440 x 932 gives 155.8 x 28.2. Treat it as a placeholder, because macOS may
  clamp the menu bar height.
- The variant gate prints `PROVISIONAL` beside any result that used a derived or unknown preset
  and does not count it as proof.

### 5.4 Content fakes (DEBUG)
- `--fake-now 2026-09-24T12:59:00`: `ClockModel(clock:)` and the calendar's `now`. A Thursday
  at 12:59 gives the widest time ("12:59 PM") and the widest German date ("Donnerstag, 24. September").
- `--fake-battery <0-100>[,charging|,plugged]`: a `PowerSourceReading` stub into
  `BatteryMonitor(reader:)`. Cases: 7 (red, one digit) and 100 charging (four characters).
- `--fake-calendar busy|empty|denied`: `CalendarModel(service: FakeCalendarService(...))`.
  `busy` has six events, one titled with 90 characters and one starting in 1 h 45 m (the
  collapsed chip worst case).
- `--demo-track default|long|cjk|noartist|emoji`: `DemoNowPlayingSource` track lists.
  `long` is a 90-character title and a 70-character artist; `cjk` is
  「夜明けのハーバーライトへの長い道」 by 「潮騒オーケストラ」.

### 5.5 The matrix
Steps per variant: `retract` (collapsed), `hover_in` (generic peek), `np_start`, `np_track`,
`np_open`, `open`, `ai_streaming`, `ai_peek`.

| Id | Display | Locale and clock | Content | A11y |
|---|---|---|---|---|
| V01 | mba15-morespace | `en_US@hours=h12` | long track, busy calendar, battery 100 charging | |
| V02 | mba15-morespace | `en_US@hours=h23` | default | |
| V03 | mba15-morespace | `it_IT`, `(it)` | busy, battery 7 | |
| V04 | mba15-morespace | `de_DE`, `(de)` | long track | |
| V05 | mba15-morespace | `ja_JP@hours=h12`, `(ja)` | cjk track | |
| V06 | mba15-morespace | `en_US@hours=h12` | noartist, empty calendar, three shelf items with long names | |
| V07 | mba15-morespace | `en_US` | default | reduce-motion |
| V08 | mba15-morespace | `en_US` | default | increase-contrast |
| V09 | mba15-morespace | `en_US` | default, `-display.notchWidthOverride 240` | |
| V10 | mba15-default | `de_DE` | long track | |
| V11 | mbp14 | `en_US@hours=h12` | busy | |
| V12 | mbp16 | `it_IT` | long track | |
| V13 | notchless-builtin | `en_US@hours=h12` | default, blend on | |
| V14 | notchless-builtin | `en_US@hours=h12` | default, `-display.blendCollapsed NO` | |
| V15 | external-4k | `de_DE` | busy | |
| V16 | external-1080p | `en_US@hours=h12` | long track | |

One case, as the gate runs it:
```bash
APP=build/gh-notch.app/Contents/MacOS/gh-notch
"$APP" --demo-hold np_open --snapshot build/variants/V01/np_open \
  -AppleLocale "en_US@hours=h12" -AppleLanguages "(en)" \
  --fake-display mba15-morespace --fake-now 2026-09-24T12:59:00 \
  --fake-battery 100,charging --fake-calendar busy --demo-track long
```
`tools/variants.json` holds the rows; `tools/variant-gate.sh` loops rows times steps with the
same wait-for-the-3000-ms-sidecar logic as `tools/snapshot.sh`, then runs
`python3 -I tools/layout-check.py build/variants --variants tools/variants.json`.
Reduce Motion rows add one check: the `content` channel in the motion log never shows blur or
scale (run that step with `GHNOTCH_MOTION_LOG`).

## 6. The layout gate

### 6.1 How it finds edges: probes plus ink
Pixel heuristics alone guess which blob is which. Instead the app reports where each element is
and the checker measures the ink inside that place.

- `Notch/LayoutProbe.swift`:
  `func layoutProbe(_ id: String, role: NotchType.Role? = nil, kind: ProbeKind = .text) -> some View`.
  In DEBUG it records `frame(in: .global)` through `onGeometryChange` into
  `LayoutProbe.shared[id]`, and removes the id `onDisappear`, so a view that left leaves no
  stale frame. In release it returns `self`.
- `kind` is `.text`, `.symbol`, `.box` (field, drop zone, art, divider) or `.island`.
- Attach the probe directly to the `Text`, inside any trim, so the frame is the natural line
  box. Baseline = `minY + role.ascender` (first line), `maxY - role.descent` (last line).
- `SnapshotRecorder` merges `"probes": {id: {"rect": [x, y, w, h], "kind": ..., "ascender": ..., "descent": ..., "capHeight": ...}}`
  into the `.json` sidecar.

Probe ids (stable, the spec file refers to them):
- Island and expanded: `island`, `panel.column`, `cmd.field`, `cmd.fieldIcon`,
  `cmd.fieldText`, `cmd.hints`, `cmd.badge`, `cmd.answer`, `cmd.actions`, `cmd.thinking`.
- Sections: `divider.<n>`, `cal.header`, `cal.row.<i>`, `cal.hint`, `shelf.header`, `shelf.box`.
- Now Playing card: `np.art`, `np.title`, `np.artist`, `np.source`, `np.bar`, `np.times`,
  `np.controls`.
- Status row: `status.clock`, `status.date`, `status.battery`, `status.batteryText`, `status.gear`.
- Collapsed and small islands: `flank.time`, `flank.chip`, `flank.battery`, `wing.leading`,
  `wing.trailing`, `peek.art`, `peek.title`, `peek.subtitle`.

**Ink** is an opaque island pixel (alpha 255 in the `.rgba` sidecar) whose max channel is at
least 64. Text and glyphs are at least 97 (tertiary 0.38); fills, hairline, track and dashed border
are at most 41, so the threshold separates them with margin. Coloured ink (battery green, badge
orange, accent) passes on the max channel. Boxes are measured by their probe rect, everything
else by the ink bbox inside its rect grown by 1 pt.

### 6.2 Rules
Tokens are read from `gh-notch/Notch/NotchSpacing.swift` with the regex
`static let (\w+): CGFloat = ([0-9.]+)`. The checker never carries its own copy.

| Rule | Snapshots | Measures | Pass |
|---|---|---|---|
| L1 inset symmetry | expanded | leftmost and rightmost ink or box edge of `panel.column` against the island bbox | each side = `panelSide` (box edges exact, ink +0..1.5), left minus right within 1 pt |
| L2 bottom | expanded | island bottom minus `status.date` baseline | `panelBottom` within 1 pt |
| L3 baselines | expanded | `status.clock` vs `status.batteryText` baselines; `status.gear` ink centre vs % cap centre | 0.5 pt; 1 pt |
| L4 rhythm | expanded | divider to next first ink; header baseline to content; last baseline or box to divider | `section`, `header`, `section`, each within 1 pt |
| L5 clipping | all | every text probe's ink lies inside the island bbox shrunk by 1 pt and inside its parent column; no ink row under 3 px high touches a scroll window edge | zero violations |
| L6 overlap | all | ink bboxes of leaf probes intersect | no intersection over 0.5 pt |
| L7 flanks | collapsed, activity, peek, hud | `flank.time` ink right to island left; island right to `flank.battery` ink left; cap centre vs band centre | 12..13 pt each, within 1 pt of each other; 0.5 pt |
| L8 small islands | activity, peek | wing ink to island side; peek art to left and bottom; peek text to right | `islandInset` within 1 pt; text at least `islandInset` |
| L9 columns | expanded with an answer | `cmd.badge` centre vs `cmd.fieldIcon` centre; `cmd.answer` left vs `cmd.fieldText` left | 1 pt each |

### 6.3 The hidden-node pitfall
A pixel gate here once read hidden nodes (empty text) as defects. The rules that stop that, and
the opposite mistake of reading a hidden node as a pass:
- Every probe is classified before any rule runs: `measured` (ink or box found),
  `invisible` (rect present, no ink: hidden, faded or clipped away), `absent` (not in the
  sidecar), `stale` (rect outside the island and the flank strip).
- Rules only use `measured` probes. An invisible probe is neither a pass nor a defect on its
  own.
- `tools/layout-spec.json` lists, per step, the probes that must be `measured`
  (`np_open` needs `np.title`, `np.art`, `np.bar`, `status.date`, ...). A required probe in any
  other class fails with its class named: "np_open/022: np.title invisible (hidden, clipped or
  not rendered)".
- Every rule prints `Ln: inspected S snapshots, M measurements, F failures`. A rule with
  S = 0 or M = 0 fails. The run fails when the directory holds no sidecars at all.

### 6.4 Files
- `tools/layout-gate.sh [dir]`: runs `tools/snapshot.sh` when no dir is given, then
  `python3 -I tools/layout-check.py <dir>`, with `set -o pipefail`, exit code passed through.
  Never pipe the checker into `tail` without pipefail.
- `tools/lib/snapshot_io.py`: the sidecar loader, moved out of `visual-check.py`'s `Snap`.
  Under `-I` the script directory is not on `sys.path`, so `layout-check.py` inserts
  `Path(__file__).parent / "lib"` itself.
- `tools/layout-check-selftest.sh`: builds synthetic sidecars with numpy (black island,
  white text blocks at known places, probes in the JSON). It asserts: the correct layout passes;
  the column shifted 4 px fails L1; a probe with its ink erased is reported `invisible` and fails
  as required; an empty directory exits 1 with "inspected 0".

### 6.5 Proving it fails before the fix
Step 2 of the plan, on the build with probes but no token changes. The gate must fail, with at least:
- **L1** on `np_open`: left 10.0, right 9.5, want 16.
- **L2**: date baseline 19.5 above the bottom, want 24.
- **L3**: battery % 1.5 pt below the clock baseline.
- **L4**:
  - divider to TODAY caps 14.5;
  - SHELF to box 8.5;
  - divider to clock caps 18.5.
- **L7** on `hover_in`: `flank.time` and `flank.battery` absent or invisible.
- **L8** on `np_start` and `ai_orb`: insets 11.5, 13.5 and 14.5.
- **L9** on `ai_streaming`: badge 10.5 pt, text 14 pt off its column.

If any of these passes on the unchanged build, the checker is wrong: fix the checker before
touching a view. Save the output as `docs/design/layout-gate-before.txt`.

### 6.6 Proving it still bites after the fix
With the gate green, make each of these changes one at a time, rebuild, rerun, revert:
- remove `minWidth: 0` from `MarqueeText`, so L1 fails on `np_open`;
- set `panelBottom` to 16, so L2 fails;
- set the status row back to `.center`, so L3 fails.
Write the three red outputs to `docs/design/layout-gate-mutations.txt`. A mutation that survives
means a weak rule; fix the rule, never the threshold.

## Open decisions for Ayman

- **D1, collapsed font.** Use the system menu bar font (13 regular) so time and battery read as
  part of the menu bar (recommended), or keep SF Rounded medium as a brand mark. Cost of
  switching: the collapsed numerals look plainer.
- **D2, notchless collapsed look.** Recommended: always draw the pill on notchless and external
  displays, so there is something to hover. Cost: a black pill on a light menu bar.
- **D3, sampling presets.**
  - Switching this Mac's display mode three times (System Settings, Displays) gives real
    values for the three MacBook Air 15 in presets.
  - The 14 in and 16 in presets need `--dump-geometry` run once on those machines.
  - Until then those variants stay marked PROVISIONAL.
- **D4, flanks over the menu bar.** The flanks draw over whatever the system puts beside the
  notch: app menus on the left, status items on the right. No public API reports how crowded
  those areas are. Accept it as it is, or add a setting to hide the right flank.
- **D5, small-island radius (optional).** With the 12 pt inset the 28 pt peek tile would be
  concentric with an 18 pt bottom radius instead of 14. This changes the island shape in
  `IslandGeometry.Style.transient`, so it reruns the motion gates.

## Decisions taken overnight (2026-12-13, orchestrator, reversible)

Ayman was away, so the recommended options were taken; each is one token or one branch to revert.
- D1: collapsed time and battery use the system menu bar font, 13 regular, monospaced digits.
- D2: notchless and external displays always draw the pill.
- D3: no display-mode switching on this Mac while unattended. Current-mode values are sampled with
  `--dump-geometry`; 14 in and 16 in presets stay PROVISIONAL until sampled on those machines.
- D4: accepted as is for v0.6; a "hide right flank" setting is listed for Ayman in the morning report.
- D5: transient islands get the 18 pt concentric bottom radius; motion gates rerun.
