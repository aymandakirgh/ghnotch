import AppKit
import SwiftUI

extension ArtworkRGB {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }
}

/// Album art with continuous corners, or a quiet placeholder while there is none.
struct ArtworkTile: View {
    let image: NSImage?
    let size: CGFloat
    var cornerRadius: CGFloat?

    var body: some View {
        let radius = cornerRadius ?? size * 0.22
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    NotchPalette.tileFill
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(NotchPalette.textSecondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(NotchPalette.border, lineWidth: 0.5))
    }
}

/// Frame-by-frame state of the faux equalizer. A plain class, not observable: the
/// timeline reads it every frame and nothing else depends on it.
@MainActor
final class VisualizerClock {
    private(set) var bars: [Double]
    private let barCount: Int

    init(barCount: Int) {
        self.barCount = barCount
        self.bars = Array(repeating: 0, count: barCount)
    }

    func frame(at date: Date, isPlaying: Bool) -> [Double] {
        bars = NowPlayingVisualizer.step(
            previous: bars,
            barCount: barCount,
            phase: date.timeIntervalSinceReferenceDate,
            isPlaying: isPlaying
        )
        return bars
    }

    /// Flat and still: nothing left to animate.
    var isSettled: Bool { bars.allSatisfy { $0 < 0.01 } }
}

/// The bar visualizer: rounded bars rising from a shared baseline, tinted with the
/// artwork colour. Paused, the bars settle to dots and the clock stops.
struct VisualizerBarsView: View {
    let isPlaying: Bool
    let tint: Color
    var barCount = 5
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 2.5
    var height: CGFloat = 16

    @State private var clock: VisualizerClock
    @State private var settled = true

    init(isPlaying: Bool, tint: Color, barCount: Int = 5, barWidth: CGFloat = 3,
         spacing: CGFloat = 2.5, height: CGFloat = 16) {
        self.isPlaying = isPlaying
        self.tint = tint
        self.barCount = barCount
        self.barWidth = barWidth
        self.spacing = spacing
        self.height = height
        _clock = State(initialValue: VisualizerClock(barCount: barCount))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: MotionClock.scale / 30.0, paused: settled && !isPlaying)) { context in
            let bars = clock.frame(at: MotionClock.date(context.date), isPlaying: isPlaying)
            HStack(alignment: .center, spacing: spacing) {
                ForEach(bars.indices, id: \.self) { index in
                    Capsule()
                        .fill(tint)
                        .frame(width: barWidth, height: max(barWidth, height * CGFloat(bars[index])))
                }
            }
            .frame(height: height)
            .onChange(of: context.date) {
                if !isPlaying, clock.isSettled { settled = true }
            }
        }
        .onChange(of: isPlaying, initial: true) { _, playing in
            if playing { settled = false }
        }
        .accessibilityHidden(true)
    }
}

/// The app that owns the session, as its Dock icon.
enum NowPlayingSourceApp {
    private static let cache = NSCache<NSString, NSImage>()

    @MainActor
    static func icon(forBundleID bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let hit = cache.object(forKey: bundleID as NSString) { return hit }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(icon, forKey: bundleID as NSString)
        return icon
    }

    @MainActor
    static func name(forBundleID bundleID: String?) -> String? {
        guard let bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return nil }
        return FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
    }
}
