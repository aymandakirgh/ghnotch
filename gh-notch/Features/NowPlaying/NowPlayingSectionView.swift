import SwiftUI

/// The expanded panel's Now Playing section: art over a soft glow in its own colour,
/// title and artist as marquees, the app that owns the session, a scrubber and the
/// transport controls. Only shown while there is a track.
struct NowPlayingSectionView: View {
    let store: NowPlayingStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let accent = store.accent ?? .white
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                artwork(accent: accent)
                VStack(alignment: .leading, spacing: 3) {
                    MarqueeText(
                        text: store.state.title ?? "",
                        font: .system(size: 14, weight: .semibold),
                        color: NotchPalette.textPrimary
                    )
                    .layoutProbe("np.title", kind: .box)
                    MarqueeText(
                        text: store.state.artist ?? "",
                        font: .system(size: 12),
                        color: NotchPalette.textSecondary
                    )
                    .layoutProbe("np.artist", kind: .box)
                    sourceApp
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            NowPlayingScrubber(store: store, tint: accent.color)
                .layoutProbe("np.bar", kind: .box)
            NowPlayingControls(store: store)
                .layoutProbe("np.controls", kind: .symbol)
        }
    }

    private func artwork(accent: ArtworkRGB) -> some View {
        ZStack {
            // The glow is the cover's own colour, blurred, behind the sharp tile.
            RoundedRectangle(cornerRadius: Self.artSize * 0.22, style: .continuous)
                .fill(accent.color)
                .frame(width: Self.artSize, height: Self.artSize)
                .blur(radius: 22)
                .opacity(NotchPalette.glow)
            ArtworkTile(image: store.artwork, size: Self.artSize)
        }
        .frame(width: Self.artSize, height: Self.artSize)
        .layoutProbe("np.art", kind: .box)
        .id(store.state.trackIdentity)
        .transition(.opacity)
        .animation(NotchMotion.animation(for: .contentIn, reduceMotion: reduceMotion), value: store.state.trackIdentity)
    }

    @ViewBuilder
    private var sourceApp: some View {
        let bundleID = store.state.bundleID
        if let icon = NowPlayingSourceApp.icon(forBundleID: bundleID) {
            HStack(spacing: 5) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 14, height: 14)
                if let name = NowPlayingSourceApp.name(forBundleID: bundleID) {
                    Text(name)
                        .font(.system(size: 10))
                        .foregroundStyle(NotchPalette.textTertiary)
                        .lineLimit(1)
                }
            }
            .padding(.top, 2)
        }
    }

    static let artSize: CGFloat = 68
}

/// Progress bar with elapsed and remaining time in monospaced digits. Position is
/// extrapolated from the last update every frame; a drag previews locally and seeks once,
/// when it ends.
struct NowPlayingScrubber: View {
    let store: NowPlayingStore
    let tint: Color

    @State private var dragFraction: Double?
    @State private var hovering = false

    var body: some View {
        let duration = store.state.duration
        let idle = !store.state.isPlaying && dragFraction == nil
        TimelineView(.animation(minimumInterval: MotionClock.scale / 30.0, paused: idle)) { context in
            let date = MotionClock.date(context.date)
            let fraction = dragFraction ?? store.progress(at: date)
            let elapsed = dragFraction.map { $0 * duration } ?? store.elapsed(at: date)
            VStack(spacing: 5) {
                track(fraction: fraction, duration: duration)
                HStack {
                    Text(NowPlayingLogic.timeLabel(elapsed))
                    Spacer()
                    Text(duration > 0 ? "-" + NowPlayingLogic.timeLabel(duration - elapsed) : "")
                }
                .font(.system(size: 10, weight: .regular, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textSecondary)
            }
        }
    }

    private func track(fraction: Double, duration: TimeInterval) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(NotchPalette.track)
                Capsule()
                    .fill(tint)
                    .frame(width: max(0, width * min(1, max(0, fraction))))
            }
            .frame(height: hovering || dragFraction != nil ? 6 : 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(duration > 0 ? scrub(width: width) : nil)
            .onHover { hovering = $0 }
            .animation(NotchMotion.micro, value: hovering)
        }
        .frame(height: 14)
    }

    private func scrub(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                dragFraction = Self.fraction(x: value.location.x, width: width)
            }
            .onEnded { value in
                let target = Self.fraction(x: value.location.x, width: width)
                dragFraction = nil
                store.seek(toFraction: target)
            }
    }

    static func fraction(x: CGFloat, width: CGFloat) -> Double {
        guard width > 0, x.isFinite else { return 0 }
        return Double(min(1, max(0, x / width)))
    }
}

/// Previous, play/pause, next. Each press springs on the press role; the centre glyph
/// swaps between play and pause with a symbol replace.
struct NowPlayingControls: View {
    let store: NowPlayingStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 30) {
            button("backward.fill", size: 15, label: "Previous") { store.previous() }
            button(store.state.isPlaying ? "pause.fill" : "play.fill", size: 22, label: "Play or pause") {
                store.togglePlayPause()
            }
            .animation(NotchMotion.animation(for: .contentIn, reduceMotion: reduceMotion), value: store.state.isPlaying)
            button("forward.fill", size: 15, label: "Next") { store.next() }
        }
        .frame(maxWidth: .infinity)
        .disabled(!store.isAvailable)
    }

    private func button(_ symbol: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(NotchPalette.textPrimary)
                .frame(width: 36, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressSpringButtonStyle())
        .accessibilityLabel(label)
    }
}

/// Scales down on press and springs back on the press role.
struct PressSpringButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressSpringBody(configuration: configuration)
    }

    private struct PressSpringBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? CGFloat(MotionTuning.pressScale) : 1)
                .animation(
                    NotchMotion.animation(for: .press, reduceMotion: reduceMotion),
                    value: configuration.isPressed
                )
        }
    }
}
