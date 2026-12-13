#if DEBUG
import AppKit
import Foundation

/// The now-playing source `--demo` runs on, so the run is deterministic and never touches
/// the real adapter or any player. The demo driver pushes states through `emit(_:)`.
final class DemoNowPlayingSource: NowPlayingControllableSource, @unchecked Sendable {

    private let lock = NSLock()
    private var continuation: AsyncStream<NowPlayingState>.Continuation?
    private var pending: [NowPlayingState] = []

    var updates: AsyncStream<NowPlayingState> {
        AsyncStream { continuation in
            lock.lock()
            self.continuation = continuation
            let backlog = pending
            pending = []
            lock.unlock()
            backlog.forEach { continuation.yield($0) }
        }
    }

    func probe() async -> Bool { true }
    func send(_ command: NowPlayingCommand) async {}
    func seek(to seconds: TimeInterval) async {}

    /// Deliver a state to the store (buffered until the store has subscribed).
    func emit(_ state: NowPlayingState) {
        lock.lock()
        let target = continuation
        if target == nil { pending.append(state) }
        lock.unlock()
        target?.yield(state)
    }

    // MARK: Scripted tracks

    static let first = NowPlayingState(
        title: "Midnight Overture", artist: "Northern Lights Ensemble", album: "Ritual",
        elapsed: 42, duration: 214, isPlaying: true, bundleID: "com.apple.Music",
        artworkData: cover(red: 0.86, green: 0.25, blue: 0.38)
    )

    /// A longer title and artist, so the peek's marquee has something to scroll.
    static let second = NowPlayingState(
        title: "The Long Way Back to the Harbour Lights", artist: "Marguerite Oyelaran & The Slow Tide Orchestra",
        album: "Harbour", elapsed: 0, duration: 187, isPlaying: true, bundleID: "com.apple.Music",
        artworkData: cover(red: 0.18, green: 0.52, blue: 0.86)
    )

    /// A flat two-tone square as PNG: deterministic art with a known colour.
    static func cover(red: CGFloat, green: CGFloat, blue: CGFloat) -> Data? {
        let side = 96
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        for x in 0..<side {
            for y in 0..<side {
                let shade = 0.55 + 0.45 * CGFloat(x + y) / CGFloat(2 * side)
                rep.setColor(NSColor(deviceRed: red * shade, green: green * shade, blue: blue * shade, alpha: 1),
                             atX: x, y: y)
            }
        }
        return rep.representation(using: .png, properties: [:])
    }
}
#endif
