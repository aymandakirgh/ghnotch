import Foundation

/// Every spring role the notch UI animates with. Pure data: no SwiftUI import, so
/// `tools/motion-check.swift` can compile this file on its own and prove the
/// constants against `MotionTargets` before anything runs.
enum MotionRole: CaseIterable, Equatable {
    /// Collapsed (or transient) to a larger island.
    case open
    /// Anything to collapsed.
    case close
    /// Pointer enters a non-collapsed island (scale up).
    case hoverIn
    /// Pointer leaves (scale back).
    case hoverOut
    /// Mouse down / release.
    case press
    /// Activity island appears (width up).
    case widen
    /// Activity island leaves (width down).
    case retract
    /// Staged content arrives.
    case contentIn
    /// Staged content leaves.
    case contentOut
}

/// A SwiftUI `Animation.spring(response:dampingFraction:)` pair.
struct SpringSpec: Equatable {
    let response: Double
    let dampingFraction: Double

    /// SwiftUI's mass-1 mapping: stiffness = (2π / response)².
    var stiffness: Double {
        let omega = 2 * Double.pi / response
        return omega * omega
    }

    /// Damping coefficient = 4π · dampingFraction / response.
    var damping: Double {
        4 * Double.pi * dampingFraction / response
    }
}

/// Single source of truth for the spring constants and the fixed interaction numbers.
/// `NotchMotion` maps these onto `Animation`; nothing else holds a spring literal.
enum MotionTuning {

    static func spec(for role: MotionRole) -> SpringSpec {
        switch role {
        case .open: return SpringSpec(response: 0.38, dampingFraction: 0.66)
        case .close: return SpringSpec(response: 0.24, dampingFraction: 0.95)
        case .hoverIn: return SpringSpec(response: 0.30, dampingFraction: 0.52)
        case .hoverOut: return SpringSpec(response: 0.28, dampingFraction: 0.85)
        case .press: return SpringSpec(response: 0.22, dampingFraction: 0.70)
        case .widen: return SpringSpec(response: 0.30, dampingFraction: 0.88)
        case .retract: return SpringSpec(response: 0.44, dampingFraction: 0.66)
        case .contentIn: return SpringSpec(response: 0.28, dampingFraction: 1.0)
        case .contentOut: return SpringSpec(response: 0.20, dampingFraction: 1.0)
        }
    }

    /// The shell leads: content starts this long after the island starts moving.
    static let contentInDelay: Double = 0.05

    /// Content stage: where an arriving (or leaving) section sits at rest-off.
    static let contentBlur: Double = 10
    static let contentScaleX: Double = 0.75

    /// Micro-interaction targets.
    static let hoverScale: Double = 1.06
    static let pressScale: Double = 0.95
    static let hoverShadowFade: Double = 0.3
    /// Hover highlights and icon scale (a fixed ease, not a spring).
    static let microDuration: Double = 0.12

    /// Reduce Motion: no overshoot, a short ease.
    static let reduceMotionDuration: Double = 0.15

    /// AI command bar: a freshly arrived chunk of the answer fades and un-blurs in this long.
    static let chunkFadeDuration: Double = 0.12
    /// Blur radius (pt) of a chunk that has just arrived.
    static let chunkBlur: Double = 4
    /// Seconds for the thinking highlight to cross the input border once (and for the label shimmer).
    static let thinkingSweepPeriod: Double = 1.6
    /// The island orb's breathing period while the model is thinking.
    static let orbBreathPeriod: Double = 2.4
    /// Breathing depth of the orb scale (+/- around 1).
    static let orbBreathDepth: Double = 0.12
    /// How much the orb swells per streamed chunk, and the time constant of its decay.
    static let orbPulseGain: Double = 0.28
    static let orbPulseDecay: Double = 0.22
}

/// What each role must achieve on a unit step (PROGRESS.md "Motion targets").
/// Overshoot is a percentage of the step; settle is the time to stay inside a 2 % band.
struct RoleTarget: Equatable {
    let overshootMin: Double
    let overshootMax: Double
    let settleMax: Double
}

enum MotionTargets {
    static let band: Double = 0.02

    static func target(for role: MotionRole) -> RoleTarget {
        switch role {
        case .open: return RoleTarget(overshootMin: 4, overshootMax: 8, settleMax: 0.420)
        case .close: return RoleTarget(overshootMin: 0, overshootMax: 2, settleMax: 0.260)
        case .hoverIn: return RoleTarget(overshootMin: 10, overshootMax: 20, settleMax: 0.500)
        case .hoverOut: return RoleTarget(overshootMin: 0, overshootMax: 5, settleMax: 0.400)
        case .press: return RoleTarget(overshootMin: 0, overshootMax: 10, settleMax: 0.350)
        case .widen: return RoleTarget(overshootMin: 0, overshootMax: 2, settleMax: 0.340)
        case .retract: return RoleTarget(overshootMin: 4, overshootMax: 8, settleMax: 0.500)
        case .contentIn: return RoleTarget(overshootMin: 0, overshootMax: 2, settleMax: 0.400)
        case .contentOut: return RoleTarget(overshootMin: 0, overshootMax: 2, settleMax: 0.300)
        }
    }

    /// Content must start 40-60 ms after the shell.
    static let contentDelayRange: ClosedRange<Double> = 0.040...0.060
}

/// Numeric response of a spring to a unit step, integrated the way SwiftUI models it:
/// mass 1, stiffness (2π/response)², damping 4π·ζ/response, starting at rest.
struct SpringResponse: Equatable {
    /// Peak excursion past the target, percent of the step (0 when it never crosses).
    let overshootPercent: Double
    /// Seconds until the value stays inside the 2 % band for good.
    let settleSeconds: Double

    static func simulate(_ spec: SpringSpec, band: Double = MotionTargets.band) -> SpringResponse {
        let step = 0.0002
        let horizon = 4.0
        let stiffness = spec.stiffness
        let damping = spec.damping
        var pos = 0.0
        var vel = 0.0
        var peak = 0.0
        var lastOutside = 0.0

        func accel(_ pos: Double, _ vel: Double) -> Double {
            -stiffness * (pos - 1) - damping * vel
        }

        var time = 0.0
        while time < horizon {
            // Classic RK4 on (pos, vel).
            let k1p = vel
            let k1v = accel(pos, vel)
            let k2p = vel + 0.5 * step * k1v
            let k2v = accel(pos + 0.5 * step * k1p, vel + 0.5 * step * k1v)
            let k3p = vel + 0.5 * step * k2v
            let k3v = accel(pos + 0.5 * step * k2p, vel + 0.5 * step * k2v)
            let k4p = vel + step * k3v
            let k4v = accel(pos + step * k3p, vel + step * k3v)
            pos += step / 6 * (k1p + 2 * k2p + 2 * k3p + k4p)
            vel += step / 6 * (k1v + 2 * k2v + 2 * k3v + k4v)
            time += step
            peak = max(peak, pos)
            if abs(pos - 1) > band { lastOutside = time }
        }
        return SpringResponse(
            overshootPercent: max(0, peak - 1) * 100,
            settleSeconds: lastOutside
        )
    }

    /// Whether this response meets the role's target (inclusive bounds).
    func meets(_ target: RoleTarget) -> Bool {
        overshootPercent >= target.overshootMin
            && overshootPercent <= target.overshootMax
            && settleSeconds <= target.settleMax
    }
}
