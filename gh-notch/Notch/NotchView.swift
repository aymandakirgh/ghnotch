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
    @State private var commandBar = CommandBarViewModel()

    @State private var gearHover = false
    @State private var hoverTask: Task<Void, Never>?
    @State private var fillVisible = true
    @State private var fillTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            if viewModel.state == .collapsed {
                collapsed.transition(.opacity)
            }
        }
        .modifier(IslandScaleEffect(scale: viewModel.islandScale))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { setFill(fillTarget) }
        .onChange(of: peekText, initial: true) { _, text in
            viewModel.peekTextWidth = PeekTextMeasure.width(title: text.title, artist: text.artist)
        }
        .onChange(of: fillTarget) { _, target in applyFill(target) }
        .onChange(of: commandBar.shouldStayOpen) { _, active in
            viewModel.setPin(.commandBar, active)
        }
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

    // MARK: - Collapsed: status flanking the physical notch (v0.3 look preserved)

    private var collapsed: some View {
        HStack(spacing: 0) {
            // Left of the notch: the next event (when granted) + time, hugging the
            // camera. Only this group carries a hit shape — the empty flank stays
            // click-through so menu-bar items beside the notch keep working.
            HStack(spacing: 8) {
                if calendar.permission == .granted, let next = calendar.nextEvent {
                    CalendarChip(event: next, now: clock.now)
                }
                Text(clock.timeText)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(NotchPalette.textPrimary)
            }
            .contentShape(Rectangle())
            .onTapGesture { viewModel.handle(.tap) }
            .padding(.trailing, collapsedGap)
            .frame(width: viewModel.sideWidth, alignment: .trailing)

            // The notch itself — dwell-hover (or click) to open. The shell draws the
            // island extension (unless blendCollapsed); this region only takes input.
            Color.clear
            .frame(width: viewModel.collapsedNotchWidth)
            .contentShape(Rectangle())
            .onHover { dwellHover($0) }
            .onTapGesture { viewModel.handle(.tap) }

            // Right of the notch: battery, hugging the camera.
            collapsedBattery
                .contentShape(Rectangle())
                .onTapGesture { viewModel.handle(.tap) }
                .padding(.leading, collapsedGap)
                .frame(width: viewModel.sideWidth, alignment: .leading)
        }
        .frame(height: viewModel.collapsedNotchHeight)
    }

    /// Hover on the notch (or the music island) opens the panel after the dwell delay.
    private func dwellHover(_ hovering: Bool) {
        hoverTask?.cancel()
        hoverTask = nil
        guard hovering else { return }
        let dwell = settings.hoverDwell
        hoverTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(dwell * 1_000_000_000))
            guard !Task.isCancelled else { return }
            viewModel.handle(.hoverEnter)
        }
    }

    /// Gap between the time/battery and the notch edge.
    private let collapsedGap: CGFloat = 10

    private var collapsedBattery: some View {
        HStack(spacing: 5) {
            Image(systemName: collapsedBatterySymbol)
                .font(.system(size: 13))
                .foregroundStyle(collapsedBatteryTint)
                .symbolRenderingMode(.hierarchical)
            Text("\(battery.snapshot.percent)%")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textPrimary)
        }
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
                // Only the music island opens on hover; a hud must not yank the panel open.
                if case .activity(ActivityID.nowPlaying) = viewModel.state { dwellHover(hovering) }
            }
            .modifier(IslandPointerTracking(viewModel: viewModel, onExit: nil))
    }

    @ViewBuilder
    private func transientContent(size: CGSize) -> some View {
        let band = viewModel.collapsedNotchHeight
        let notchWidth = viewModel.collapsedNotchWidth
        let wing = max(0, (size.width - notchWidth) / 2)
        switch viewModel.state {
        case .activity(ActivityID.nowPlaying):
            NowPlayingActivityView(store: nowPlaying, notchWidth: notchWidth, wingWidth: wing, bandHeight: band)
                .transition(.opacity)
        case .peek(let content) where content.isNowPlaying:
            NowPlayingPeekView(
                store: nowPlaying,
                bandHeight: band,
                metrics: (viewModel.layout?.metrics ?? .standard)
            )
            .transition(.opacity)
        default:
            Image(systemName: transientSymbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(NotchPalette.textPrimary)
                .frame(width: size.width, height: size.height, alignment: .bottom)
                .transition(.opacity)
        }
    }

    private var transientSymbol: String {
        switch viewModel.state {
        case .hud(.volume): return "speaker.wave.2.fill"
        case .hud(.brightness): return "sun.max.fill"
        case .hud(.keyboardBacklight): return "keyboard"
        case .hud(.capsLock): return "capslock.fill"
        case .hud(.charging): return "bolt.fill"
        case .activity: return "circle.hexagongrid.fill"
        case .peek: return "music.note"
        case .collapsed, .expanded: return "circle"
        }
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
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(sections) { section in
                sectionBody(section)
                if section != sections.last {
                    Divider().overlay(NotchPalette.hairline)
                }
            }
        }
        .padding(16)
        .animation(NotchMotion.animation(for: .widen, reduceMotion: reduceMotion), value: nowPlaying.state.hasTrack)
        .onExitCommand { viewModel.handle(.escape) }
        .task {
            // Expanding the panel is the user activating the feature — only now do
            // we (lazily) request calendar access, never at launch.
            await calendar.requestAccess()
        }
        .onDisappear {
            commandBar.reset()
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
        HStack(alignment: .center, spacing: 12) {
            ClockView(model: clock)
            Spacer(minLength: 8)
            BatteryView(monitor: battery)
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(gearHover ? NotchPalette.textPrimary : NotchPalette.textSecondary)
                    .scaleEffect(gearHover ? 1.1 : 1.0)
            }
            .buttonStyle(.plain)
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
            try? await Task.sleep(nanoseconds: UInt64(IslandFill.hideDelay * 1_000_000_000))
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
        nowPlaying: NowPlayingStore(sources: [:])
    )
    .frame(width: 480, height: 220)
    .background(Color.gray)
}
