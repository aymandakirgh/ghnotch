#if DEBUG
import AppKit

/// DEBUG-only: captures every frame of `--demo-reel` to numbered PNGs for `tools/render-reel.sh`.
/// `--record <dir> [--fps 30]` turns it on.
///
/// Each frame goes through the same `cacheDisplay` path as `SnapshotRecorder`, after the panel
/// was told to redraw and the run loop given a turn, so a frame never shows the view a tick
/// behind. A capture takes longer than one frame at 2x, so the loop records the time each frame was
/// taken and writes `frames.txt` (an ffmpeg concat list with durations): ffmpeg resamples that to a
/// constant rate. The app runs under `--time-scale` (see `MotionClock`), so a real second of capture is
/// `scale` seconds of motion: the durations are scaled by it, and the video plays at true speed with
/// many more distinct frames than a real-time capture could take. `events` (step names with their video
/// time) go into `reel.json` for `tools/check-reel-smooth.py`.
///
/// Every frame is composited over an original backdrop (a dark-to-mid gradient, a thin menu-bar
/// strip and a drawn camera-housing silhouette at the runtime notch geometry), cropped to the
/// area around the island. `marks` name the settled moments the stills are cut from.
@MainActor
final class ReelRecorder {

    /// The camera housing and the flank either side of it that the collapsed island's status occupies.
    struct NotchMetrics {
        let width: CGFloat
        let height: CGFloat
        let side: CGFloat
    }

    /// The directory after `--record`, if any.
    static var requestedDirectory: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--record"), index + 1 < arguments.count else { return nil }
        return URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    }

    static var fps: Int {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--fps"), index + 1 < arguments.count,
              let value = Int(arguments[index + 1]), value > 0 else { return 30 }
        return value
    }

    /// Points of backdrop either side of the panel, and below the lowest island edge.
    private static let sideMargin: CGFloat = 90
    private static let islandReach: CGFloat = 600
    private static let scale = 2

    private let directory: URL
    private let panel: () -> NSWindow?
    private let notch: () -> NotchMetrics
    private var timestamps: [TimeInterval] = []
    private var marks: [String: Int] = [:]
    private var events: [(name: String, time: TimeInterval)] = []
    private var origin = ProcessInfo.processInfo.systemUptime
    private var backdrop: NSBitmapImageRep?
    private var task: Task<Void, Never>?

    init(directory: URL, panel: @escaping () -> NSWindow?, notch: @escaping () -> NotchMetrics) {
        self.directory = directory
        self.panel = panel
        self.notch = notch
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func start() {
        origin = ProcessInfo.processInfo.systemUptime
        let period = 1.0 / Double(Self.fps)
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let began = ProcessInfo.processInfo.systemUptime
                capture()
                let rest = period - (ProcessInfo.processInfo.systemUptime - began)
                try? await Task.sleep(nanoseconds: UInt64(max(0.001, rest) * 1_000_000_000))
            }
        }
    }

    /// Name the frame on screen now (the latest one captured).
    func mark(_ name: String) {
        marks[name] = timestamps.count
    }

    /// Note a scripted step at the current instant, in video seconds.
    func event(_ name: String) {
        events.append((name, (ProcessInfo.processInfo.systemUptime - origin) * MotionClock.scale))
    }

    /// Stop capturing and write the concat list and the marks.
    func finish() {
        task?.cancel()
        let period = 1.0 / Double(Self.fps)
        let scale = MotionClock.scale
        var lines: [String] = []
        for (index, stamp) in timestamps.enumerated() {
            let next = index + 1 < timestamps.count ? timestamps[index + 1] : stamp + period
            lines.append("file '\(Self.name(index + 1))'")
            lines.append(String(format: "duration %.5f", (next - stamp) * scale))
        }
        if let last = timestamps.indices.last { lines.append("file '\(Self.name(last + 1))'") }
        try? lines.joined(separator: "\n").write(
            to: directory.appendingPathComponent("frames.txt"), atomically: true, encoding: .utf8)
        let span = ((timestamps.last ?? 0) + period) * scale
        let info: [String: Any] = [
            "frames": timestamps.count, "seconds": span, "fps": Self.fps, "marks": marks, "scale": Self.scale,
            "timeScale": scale, "events": events.map { ["name": $0.name, "t": $0.time] }
        ]
        if let json = try? JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]) {
            try? json.write(to: directory.appendingPathComponent("reel.json"))
        }
    }

    private static func name(_ number: Int) -> String { String(format: "frame_%05d.png", number) }

    // MARK: Capture

    private func capture() {
        guard let window = panel(), let view = window.contentView else { return }
        view.needsDisplay = true
        CATransaction.flush()
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        window.displayIfNeeded()
        let stamp = ProcessInfo.processInfo.systemUptime - origin
        guard let island = SnapshotRecorder.cacheDisplay(view),
              let png = composite(island, size: view.bounds.size) else { return }
        do {
            try png.write(to: directory.appendingPathComponent(Self.name(timestamps.count + 1)))
            timestamps.append(stamp)
        } catch {
            return
        }
    }

    /// Canvas size in points: the panel plus side margins, down to just below the lowest island edge.
    private func canvasSize(for panelSize: CGSize) -> CGSize {
        CGSize(width: panelSize.width + 2 * Self.sideMargin, height: min(panelSize.height, Self.islandReach))
    }

    private func composite(_ island: NSBitmapImageRep, size: CGSize) -> Data? {
        let canvasPoints = canvasSize(for: size)
        let width = Int(canvasPoints.width) * Self.scale
        let height = Int(canvasPoints.height) * Self.scale
        guard let canvas = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: canvas) else { return nil }
        if backdrop == nil { backdrop = makeBackdrop(width: width, height: height) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        backdrop?.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        // The island is top-aligned: its image is taller than the canvas, so it hangs below the bottom edge.
        let fullWidth = Int(size.width) * Self.scale
        let fullHeight = Int(size.height) * Self.scale
        let target = NSRect(x: (width - fullWidth) / 2, y: height - fullHeight, width: fullWidth, height: fullHeight)
        island.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        return canvas.representation(using: .png, properties: [:])
    }

    // MARK: Backdrop

    /// The top of a MacBook screen: a calm gradient, a translucent menu-bar strip and the camera
    /// housing at the runtime notch size. Drawn once and reused for every frame.
    private func makeBackdrop(width: Int, height: Int) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let bounds = NSRect(x: 0, y: 0, width: width, height: height)
        let unit = CGFloat(Self.scale)
        NSGradient(colors: [
            NSColor(deviceRed: 0.10, green: 0.12, blue: 0.20, alpha: 1),
            NSColor(deviceRed: 0.20, green: 0.27, blue: 0.40, alpha: 1),
            NSColor(deviceRed: 0.36, green: 0.40, blue: 0.52, alpha: 1)
        ], atLocations: [0, 0.55, 1], colorSpace: .deviceRGB)?.draw(in: bounds, angle: -90)
        // A faint warm bloom low on the right, so the gradient is not a flat ramp.
        NSGradient(colors: [
            NSColor(deviceRed: 0.85, green: 0.55, blue: 0.50, alpha: 0.16),
            NSColor(deviceRed: 0.85, green: 0.55, blue: 0.50, alpha: 0)
        ])?.draw(fromCenter: NSPoint(x: bounds.maxX * 0.82, y: bounds.minY + 40 * unit), radius: 0,
                 toCenter: NSPoint(x: bounds.maxX * 0.82, y: bounds.minY + 40 * unit),
                 radius: bounds.width * 0.55, options: [])
        let metrics = notch()
        let barHeight = metrics.height * unit
        let strip = NSRect(x: 0, y: bounds.maxY - barHeight, width: bounds.width, height: barHeight)
        NSColor(deviceWhite: 1, alpha: 0.09).setFill()
        strip.fill()
        NSColor(deviceWhite: 1, alpha: 0.10).setFill()
        NSRect(x: 0, y: strip.minY, width: bounds.width, height: unit * 0.5).fill()
        drawMenuItems(in: strip, unit: unit, notchWidth: metrics.width * unit, flank: metrics.side * unit)
        drawNotch(in: bounds, width: metrics.width * unit, height: barHeight, unit: unit)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Short rounded pills either side of the notch, the shape of menu titles and status icons. They
    /// start beyond the flank the collapsed island's time and battery occupy, so nothing overlaps.
    private func drawMenuItems(in strip: NSRect, unit: CGFloat, notchWidth: CGFloat, flank: CGFloat) {
        NSColor(deviceWhite: 1, alpha: 0.30).setFill()
        let pill = strip.height * 0.30
        let gap = 12 * unit
        func draw(_ length: CGFloat, at x: CGFloat) {
            let rect = NSRect(x: x, y: strip.midY - pill / 2, width: length * unit, height: pill)
            NSBezierPath(roundedRect: rect, xRadius: pill / 2, yRadius: pill / 2).fill()
        }
        var left = strip.midX - notchWidth / 2 - flank - 14 * unit
        for length: CGFloat in [40, 26, 34] {
            left -= length * unit + gap
            draw(length, at: left)
        }
        var right = strip.midX + notchWidth / 2 + flank + 14 * unit
        for length: CGFloat in [18, 18, 30] {
            draw(length, at: right)
            right += length * unit + gap
        }
    }

    /// The camera housing: black, flush with the top edge, bottom corners rounded.
    private func drawNotch(in bounds: NSRect, width: CGFloat, height: CGFloat, unit: CGFloat) {
        let radius = 9 * unit
        let rect = NSRect(x: bounds.midX - width / 2, y: bounds.maxY - height, width: width, height: height)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX, y: rect.maxY))
        path.line(to: NSPoint(x: rect.minX, y: rect.minY + radius))
        path.appendArc(withCenter: NSPoint(x: rect.minX + radius, y: rect.minY + radius), radius: radius,
                       startAngle: 180, endAngle: 270)
        path.line(to: NSPoint(x: rect.maxX - radius, y: rect.minY))
        path.appendArc(withCenter: NSPoint(x: rect.maxX - radius, y: rect.minY + radius), radius: radius,
                       startAngle: 270, endAngle: 360)
        path.line(to: NSPoint(x: rect.maxX, y: rect.maxY))
        path.close()
        NSColor.black.setFill()
        path.fill()
    }
}
#endif
