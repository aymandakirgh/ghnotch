import Foundation

/// Faux equalizer bars for the notch. There is no audio tap behind them (that needs
/// the audio-capture permission and is a later step): the bars move while something
/// plays and settle to zero when it stops. Deterministic in `phase`, so tests and
/// previews are stable. Ballistics come from `VisualizerLogic`.
enum NowPlayingVisualizer {

    static let attack = 0.55
    static let release = 0.18

    /// Raw target heights in `0...1` for one frame. All zeros when not playing.
    static func targets(barCount: Int, phase: Double, isPlaying: Bool) -> [Double] {
        guard barCount > 0 else { return [] }
        guard isPlaying, phase.isFinite else { return Array(repeating: 0, count: barCount) }
        return (0..<barCount).map { index in
            let offset = Double(index)
            let fast = abs(sin(phase * (2.1 + 0.37 * offset) + offset * 1.7))
            let slow = 0.55 + 0.45 * sin(phase * (0.8 + 0.11 * offset) + offset * 0.9)
            return min(1, max(0, 0.15 + 0.85 * fast * slow))
        }
    }

    /// The next frame: targets for `phase`, eased from `previous` with fast attack and
    /// slow release. A bar-count change re-syncs straight to the targets.
    static func step(previous: [Double], barCount: Int, phase: Double, isPlaying: Bool) -> [Double] {
        let raw = targets(barCount: barCount, phase: phase, isPlaying: isPlaying)
        let normalized = VisualizerLogic.normalized(raw, reference: 1)
        return VisualizerLogic.smoothed(previous: previous, target: normalized, attack: attack, release: release)
    }
}
