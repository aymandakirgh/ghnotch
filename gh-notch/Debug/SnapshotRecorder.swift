#if DEBUG
import AppKit
import SwiftUI

/// DEBUG-only: renders the panel's own view hierarchy to PNG, for visual QA on a Mac
/// where Screen Recording is not granted (the screen cannot be captured, the app's own
/// views can). `--snapshot <dir>` turns it on.
///
/// The panel is transparent, so a black island on a black capture is invisible: every
/// frame is composited over a mid-grey wallpaper strip. Files are named
/// `<seq>_<step>_<ms>.png`, `ms` being the time since the step ran.
@MainActor
final class SnapshotRecorder {

    /// The directory after `--snapshot`, if any.
    static var requestedDirectory: URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--snapshot"), index + 1 < arguments.count else {
            return nil
        }
        return URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    }

    /// Instants after `open` and `widen` that catch the spring mid-flight (milliseconds).
    static let midAnimationInstants = [40, 120, 250]
    /// Where a step is captured once its springs have settled.
    static let settledInstant = 700
    /// Extra captures of a `--demo-hold` step, long after every animation ended.
    static let heldInstants = [1500, 3000]

    /// `--snapshot-renderer` skips `cacheDisplay` and uses `ImageRenderer`, to compare the two.
    private static let forceRenderer = CommandLine.arguments.contains("--snapshot-renderer")

    private let directory: URL
    private let panel: () -> NSWindow?
    private let fallback: (() -> AnyView?)?
    private var sequence = 0
    private(set) var written: [URL] = []
    private(set) var usedFallback = false

    init(directory: URL, panel: @escaping () -> NSWindow?, fallback: (() -> AnyView?)? = nil) {
        self.directory = directory
        self.panel = panel
        self.fallback = fallback
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Capture now and write `<seq>_<step>_<ms>.png`.
    @discardableResult
    func capture(step: String, ms: Int) -> URL? {
        guard let window = panel(), let view = window.contentView else { return nil }
        window.displayIfNeeded()
        var island = Self.forceRenderer ? nil : Self.cacheDisplay(view)
        if island == nil || Self.isBlank(island) {
            if let root = fallback?(), let rendered = Self.render(root, size: view.bounds.size) {
                island = rendered
                usedFallback = true
            }
        }
        guard let island, let png = Self.composite(island, size: view.bounds.size) else { return nil }
        sequence += 1
        let name = String(format: "%03d_%@_%d.png", sequence, step, ms)
        let url = directory.appendingPathComponent(name)
        do {
            try png.write(to: url)
        } catch {
            return nil
        }
        written.append(url)
        return url
    }

    // MARK: Rendering

    /// The hosting view drawn through AppKit at the backing scale (2x on a Retina panel).
    private static func cacheDisplay(_ view: NSView) -> NSBitmapImageRep? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    /// SwiftUI root rendered on its own, at 2x.
    private static func render(_ root: AnyView, size: CGSize) -> NSBitmapImageRep? {
        let renderer = ImageRenderer(content: root.frame(width: size.width, height: size.height))
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image)
    }

    /// `true` when every pixel is fully transparent or one colour.
    static func isBlank(_ rep: NSBitmapImageRep?) -> Bool {
        guard let rep, let data = rep.bitmapData else { return true }
        let count = rep.bytesPerRow * rep.pixelsHigh
        guard count >= 4 else { return true }
        let first = (data[0], data[1], data[2], data[3])
        var offset = 4
        while offset + 3 < count {
            if (data[offset], data[offset + 1], data[offset + 2], data[offset + 3]) != first { return false }
            offset += 4
        }
        return true
    }

    /// The island over a grey wallpaper strip, 2x, as PNG data.
    private static func composite(_ island: NSBitmapImageRep, size: CGSize) -> Data? {
        let scale = 2
        let width = Int(size.width) * scale
        let height = Int(size.height) * scale
        guard let canvas = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: canvas) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        // The context draws in pixels, so the 2x canvas is addressed by its pixel size.
        let bounds = NSRect(x: 0, y: 0, width: width, height: height)
        // A mid-grey that drifts warm to cool, so black, blur and shadow all read.
        NSGradient(colors: [
            NSColor(deviceRed: 0.55, green: 0.52, blue: 0.50, alpha: 1),
            NSColor(deviceRed: 0.47, green: 0.50, blue: 0.56, alpha: 1)
        ])?.draw(in: bounds, angle: 0)
        island.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1,
                    respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        return canvas.representation(using: .png, properties: [:])
    }
}
#endif
