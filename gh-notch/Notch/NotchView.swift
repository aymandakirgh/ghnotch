import SwiftUI

/// SwiftUI root rendered inside the (pre-sized, never-resizing) notch panel.
///
/// Collapsed: the v0.3 look — a thin transparent status strip at menu-bar level,
/// time to the left of the camera, battery to the right. Hover the notch (or
/// click) to open. Transients (peek/hud/activity) draw a small black island
/// dipping below the notch. Expanded: the black dropdown, height driven by its
/// measured content (capped), springing between states per `NotchMotion`.
/// Closes on Esc, click-away, swipe up, or pointer-exit (unless pinned).
struct NotchView: View {
    @Bindable var viewModel: NotchViewModel
    // System-wide models are shared across panels (PanelManager owns them);
    // the command bar's text state stays per-panel.
    let battery: BatteryMonitor
    let clock: ClockModel
    let calendar: CalendarModel
    let shelf: ShelfStore
    let nowPlaying: NowPlayingStore
    /// Owned per panel by `PanelManager`: the text state is per panel, and the answer's
    /// activity on the island must outlive the expanded content.
    let commandBar: CommandBarViewModel

    @State private var gearHover = false
    @State private var hoverTask: Task<Void, Never>?
    @State private var fillVisible = true
    @State private var fillTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    private let settings = AppSettingsStore.shared

    var body: some View {
        let geometry = viewModel.islandGeometry(for: viewModel.state)
        ZStack(alignment: .top) {
            // One persistent shell: its geometry (size, four radii, shoulder) is the only
            // thing that changes per state, so a retarget mid-flight keeps its velocity.
            IslandShell(
                geometry: geometry,
                fillVisible: fillVisible,
                strokeOpacity: viewModel.state == .expanded ? 1 : 0,
                shadowOpacity: viewModel.shadowStrength
            )
            // Section content is laid out at its final size and revealed by the shell.
            stagedContent
                .clipShape(IslandShape(geometry: geometry))
            if let shift = viewModel.flankShift(for: viewModel.state) {
                flanks(shift: shift).transition(.opacity)
            }
        }
        .modifier(IslandScaleEffect(scale: viewModel.islandScale))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { setFill(fillTarget) }
        .onChange(of: peekText, initial: true) { _, text in
            // The AI peek sizes itself from its own line.
            guard !isAIPeek else { return }
            viewModel.peekTextWidth = PeekTextMeasure.width(title: text.title, artist: text.artist)
        }
        .onChange(of: fillTarget) { _, target in applyFill(target) }
        .onChange(of: commandBar.shouldStayOpen) { _, active in
            viewModel.setPin(.commandBar, active)
        }
        .onChange(of: commandBar.phase) { old, new in applyAnswerActivity(from: old, to: new) }
        .onChange(of: calendar.isRequestingAccess) { _, active in
            viewModel.setPin(.permissionDialog, active)
        }
        .onChange(of: shelf.isDraggingOut) { _, active in
            viewModel.setPin(.shelfDrag, active)
            // A drag-out session swallows the mouse-up; do not leave the island pressed.
            if active { viewModel.setPressed(false) }
        }
    }

    @ViewBuilder
    private var stagedContent: some View {
        switch viewModel.state {
        case .collapsed:
            EmptyView()
        case .peek, .hud, .activity:
            transientIsland.transition(IslandContentStage.transition(reduceMotion: reduceMotion))
        case .expanded:
            expanded.transition(IslandContentStage.transition(reduceMotion: reduceMotion))
        }
    }

    // MARK: - Status flanking the physical notch (v0.3 look preserved)

    /// Time (and the next event) left of the notch, battery right of it. Collapsed they hug
    /// the notch; under a music or answer island they sit `shift` further out, past its
    /// wings, so they stay readable while the island is the resting state.
    private func flanks(shift: CGFloat) -> some View {
        let collapsedNotch = viewModel.state == .collapsed
        return HStack(spacing: 0) {
            // Left of the notch: the next event (when granted) + time, hugging the
            // camera. Only this group carries a hit shape — the empty flank stays
            // click-through so menu-bar items beside the notch keep working. The chip drops
            // first when the time needs the room (12 hour clocks); the time never truncates.
            ViewThatFits(in: .horizontal) {
                leftGroup(withChip: true)
                leftGroup(withChip: false)
            }
            .contentShape(Rectangle())
            .onTapGesture { viewModel.handle(.tap) }
            .padding(.trailing, NotchSpacing.flankGap + shift)
            .frame(width: viewModel.sideWidth + shift, alignment: .trailing)
            .frame(height: viewModel.collapsedNotchHeight, alignment: .top)

            // The notch itself — dwell-hover (or click) to open. The shell draws the
            // island extension; this region only takes input. Under
            // an island the island's own view owns hover and taps, so this one steps aside.
            Color.clear
                .frame(width: viewModel.collapsedNotchWidth)
                .contentShape(Rectangle())
                .onHover { dwellHover($0) }
                .onTapGesture { viewModel.handle(.tap) }
                .allowsHitTesting(collapsedNotch)

            // Right of the notch: battery, hugging the camera.
            collapsedBattery
                .layoutProbe("flank.battery", kind: .symbol)
                .contentShape(Rectangle())
                .onTapGesture { viewModel.handle(.tap) }
                .padding(.leading, NotchSpacing.flankGap + shift)
                .frame(width: viewModel.sideWidth + shift, alignment: .leading)
                .frame(height: viewModel.collapsedNotchHeight, alignment: .top)
        }
        .frame(height: viewModel.collapsedNotchHeight)
    }

    private func leftGroup(withChip: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NotchSpacing.inline) {
            if withChip, calendar.permission == .granted, let next = calendar.nextEvent {
                CalendarChip(event: next, now: clock.now)
            }
            Text(clock.timeText)
                .notchType(.menuBar)
                .foregroundStyle(NotchPalette.textPrimary)
                .lineLimit(1)
                .layoutProbe("flank.time", role: .menuBar)
        }
        .fixedSize()
        .padding(.top, flankTopPadding)
    }

    /// Where the capitals of the collapsed time sit: centred on the menu bar band, so the
    /// line box is placed by its baseline (`(band + cap height) / 2`, rounded to a pixel)
    /// and not by `.center`, which centres the line box and drops the caps.
    private var flankTopPadding: CGFloat {
        let role = NotchType.Role.menuBar
        let band = viewModel.collapsedNotchHeight
        let step = 1 / max(1, displayScale)
        let baseline = (((band + role.capHeight) / 2) / step).rounded() * step
        return max(0, baseline - role.ascender)
    }

    /// Hover on the notch (or the music island) opens the panel after the dwell delay.
    private func dwellHover(_ hovering: Bool) {
        hoverTask?.cancel()
        hoverTask = nil
        guard hovering else { return }
        let dwell = settings.hoverDwell
        hoverTask = Task {
            await MotionClock.sleep(dwell)
            guard !Task.isCancelled else { return }
            viewModel.handle(.hoverEnter)
        }
    }

    private var collapsedBattery: some View {
        HStack(alignment: .firstTextBaseline, spacing: NotchSpacing.xs) {
            Image(systemName: collapsedBatterySymbol)
                .font(.system(size: NotchType.Symbol.regular))
                .foregroundStyle(collapsedBatteryTint)
                .symbolRenderingMode(.hierarchical)
                .centredOnCaps(.menuBar)
            Text("\(battery.snapshot.percent)%")
                .notchType(.menuBar)
                .foregroundStyle(NotchPalette.textPrimary)
        }
        .fixedSize()
        .padding(.top, flankTopPadding)
    }

    private var collapsedBatterySymbol: String {
        let snapshot = battery.snapshot
        guard snapshot.hasBattery else { return "powerplug" }
        if snapshot.isCharging { return "battery.100percent.bolt" }
        switch snapshot.percent {
        case ..<10: return "battery.0percent"
        case ..<35: return "battery.25percent"
        case ..<60: return "battery.50percent"
        case ..<85: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private var collapsedBatteryTint: Color {
        let snapshot = battery.snapshot
        if snapshot.isCharging || snapshot.isPluggedIn { return .green }
        if snapshot.hasBattery && snapshot.percent <= 10 { return .red }
        return NotchPalette.textPrimary
    }

    // MARK: - Transients: a small island dipping below the notch
    // Music (activity and track-change peek) has real content; huds (v0.6) and the
    // other activities (v0.7) still show a placeholder glyph.

    private var transientIsland: some View {
        let size = viewModel.islandSize(for: viewModel.state)
        return transientContent(size: size)
            .frame(width: size.width, height: size.height, alignment: .top)
            .contentShape(Rectangle())
            .onTapGesture { viewModel.handle(.tap) }
            .onHover { hovering in
                // Only the music and answer islands open on hover; a hud must not yank the panel open.
                if case .activity(let id) = viewModel.state, id == .nowPlaying || id == .ai {
                    dwellHover(hovering)
                }
            }
            .modifier(IslandPointerTracking(viewModel: viewModel, onExit: nil))
    }

    // MARK: - Expanded: dropdown below the notch, content-driven height

    private var expanded: some View {
        let size = viewModel.islandSize(for: .expanded)
        return VStack(spacing: 0) {
            Color.clear.frame(height: viewModel.collapsedNotchHeight) // blends with the notch
            expandedScroll
        }
        .frame(width: size.width, height: size.height)
        .modifier(IslandPointerTracking(viewModel: viewModel, onExit: { viewModel.handle(.hoverExit) }))
    }

    /// The content column, measured so the island hugs it (capped by
    /// `NotchLayout.maxExpandedContentHeight`); scrolls only when capped.
    private var expandedScroll: some View {
        ScrollView(.vertical) {
            expandedSurface
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    viewModel.updateExpandedContentHeight(height)
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never)
    }

    private var expandedSurface: some View {
        // The Now Playing section only exists while there is a track to show.
        let sections = settings.visibleSections.filter { $0 != .nowPlaying || nowPlaying.state.hasTrack }
        return VStack(alignment: .leading, spacing: NotchSpacing.section) {
            ForEach(Array(sections.enumerated()), id: \.element) { index, section in
                sectionBody(section)
                if section != sections.last {
                    Divider().overlay(NotchPalette.hairline).layoutProbe("divider.\(index)", kind: .box)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutProbe("panel.column", kind: .box)
        .padding(.horizontal, NotchSpacing.panelSide)
        .padding(.top, NotchSpacing.panelTop)
        .padding(.bottom, NotchSpacing.panelBottom)
        .animation(NotchMotion.animation(for: .widen, reduceMotion: reduceMotion), value: nowPlaying.state.hasTrack)
        .onExitCommand {
            // Esc stops an answer in flight first; only a second Esc closes the panel.
            if commandBar.handle(.escape) == .collapse { viewModel.handle(.escape) }
        }
        .task {
            // Expanding the panel is the user activating the feature — only now do
            // we (lazily) request calendar access, never at launch.
            await calendar.requestAccess()
        }
        .onDisappear {
            commandBar.collapse()
            gearHover = false // avoid the gear re-appearing pre-hovered if collapsed via Esc
        }
    }

    @ViewBuilder
    private func sectionBody(_ section: ExpandedSection) -> some View {
        switch section {
        case .commandBar:
            CommandBarView(viewModel: commandBar)
        case .nowPlaying:
            NowPlayingSectionView(store: nowPlaying)
                .transition(IslandContentStage.transition(reduceMotion: reduceMotion))
        case .calendar:
            CalendarAgendaView(model: calendar, now: clock.now)
        case .shelf:
            ShelfView(store: shelf)
        case .statusRow:
            statusRow
        }
    }

    private var statusRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: NotchSpacing.group) {
            ClockView(model: clock)
            Spacer(minLength: NotchSpacing.s)
            BatteryView(monitor: battery)
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: NotchType.Symbol.regular, weight: .medium))
                    .foregroundStyle(gearHover ? NotchPalette.textPrimary : NotchPalette.textSecondary)
                    .scaleEffect(gearHover ? 1.1 : 1.0)
                    .layoutProbe("status.gear", kind: .symbol)
            }
            .buttonStyle(.plain)
            .centredOnCaps(.menuBar)
            .onHover { gearHover = $0 }
            .animation(NotchMotion.micro, value: gearHover)
            .help("Settings")
        }
    }
}

// MARK: - Island fill and peek sizing

extension NotchView {
    /// The track text the peek island is sized to.
    private var peekText: PeekText {
        PeekText(title: nowPlaying.state.title, artist: nowPlaying.state.artist)
    }

    /// Whether the fill should be drawn now (see `IslandFill`).
    private var fillTarget: Bool {
        IslandFill.isVisible(
            state: viewModel.state,
            hasNotch: viewModel.geometry?.hasNotch ?? false,
            blendCollapsed: settings.blendCollapsed
        )
    }

    /// Showing is immediate, hiding waits for the island to finish closing. Both happen
    /// outside any animation: the fill is opaque or absent, never half there.
    private func applyFill(_ target: Bool) {
        fillTask?.cancel()
        fillTask = nil
        guard !target else {
            setFill(true)
            return
        }
        fillTask = Task {
            await MotionClock.sleep(IslandFill.hideDelay)
            guard !Task.isCancelled else { return }
            setFill(false)
        }
    }

    private func setFill(_ value: Bool) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { fillVisible = value }
    }
}

private struct PeekText: Equatable {
    let title: String?
    let artist: String?
}

/// Hover and press tracking for a non-collapsed island: feeds the view model, which
/// springs the island scale (hoverIn / hoverOut / press) and fades the shadow.
private struct IslandPointerTracking: ViewModifier {
    let viewModel: NotchViewModel
    let onExit: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                viewModel.setPointerInside(hovering)
                if !hovering { onExit?() }
            }
            // Simultaneous, so taps, text fields and scrolling inside still get the mouse.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in viewModel.setPressed(true) }
                    .onEnded { _ in viewModel.setPressed(false) }
            )
    }
}

#Preview {
    NotchView(
        viewModel: NotchViewModel(),
        battery: BatteryMonitor(),
        clock: ClockModel(),
        calendar: CalendarModel(),
        shelf: ShelfStore(),
        nowPlaying: NowPlayingStore(sources: [:]),
        commandBar: CommandBarViewModel()
    )
    .frame(width: 480, height: 220)
    .background(Color.gray)
}
