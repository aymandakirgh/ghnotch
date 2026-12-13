import AppKit
import Foundation

/// A decoded cover: the image the island draws and the accent derived from it.
/// `NSImage` is not `Sendable`, but a decoded one is only read afterwards (drawn on the
/// main actor), never mutated, so handing it across the actor boundary is safe.
struct DecodedArtwork: @unchecked Sendable {
    let image: NSImage?
    let accent: ArtworkRGB?
}

/// Turns raw cover bytes into a `DecodedArtwork`. `async` so the store never waits on it
/// on the main actor and so a test can hold a decode open to prove ordering.
protocol ArtworkDecoding: Sendable {
    func decode(_ data: Data) async -> DecodedArtwork
}

/// The real decoder: `NSImage(data:)` plus `ArtworkColor.accent(from:)` (an ImageIO thumbnail
/// and a Core Image average, up to 20 ms for a 3000 px cover) on a background task, with the
/// last few results kept by the hash of the bytes, so a payload that comes back (a track
/// replayed, the same cover on every track of an album) is not decoded twice.
final class CachedArtworkDecoder: ArtworkDecoding, @unchecked Sendable {

    /// Covers worth keeping: the current one, the one before, and a few of an album.
    static let capacity = 4

    private let work: @Sendable (Data) -> DecodedArtwork
    private let lock = NSLock()
    private var keys: [Int] = []
    private var results: [Int: DecodedArtwork] = [:]
    private var decodes = 0

    init(work: @escaping @Sendable (Data) -> DecodedArtwork = CachedArtworkDecoder.decodeNow) {
        self.work = work
    }

    /// How many times the work ran (a cache hit does not count). A test hook.
    var decodeCount: Int { lock.withLock { decodes } }

    func decode(_ data: Data) async -> DecodedArtwork {
        let work = self.work
        return await Task.detached(priority: .userInitiated) { [self] in
            // Hashing a multi-megabyte cover is work too, so it happens here, not on the caller.
            let key = data.hashValue
            if let hit = lookup(key) { return hit }
            let decoded = work(data)
            store(decoded, key: key)
            return decoded
        }.value
    }

    private func lookup(_ key: Int) -> DecodedArtwork? {
        lock.withLock {
            guard let hit = results[key] else { return nil }
            keys.removeAll { $0 == key }
            keys.append(key)
            return hit
        }
    }

    private func store(_ decoded: DecodedArtwork, key: Int) {
        lock.withLock {
            decodes += 1
            results[key] = decoded
            keys.removeAll { $0 == key }
            keys.append(key)
            while keys.count > Self.capacity {
                results[keys.removeFirst()] = nil
            }
        }
    }

    static let decodeNow: @Sendable (Data) -> DecodedArtwork = { data in
        DecodedArtwork(image: NSImage(data: data), accent: ArtworkColor.accent(from: data))
    }
}
