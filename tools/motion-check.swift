// Analytic proof of the spring constants. Compiled with gh-notch/Notch/MotionTuning.swift
// by tools/motion-check.sh; exits non-zero when a role misses PROGRESS.md's targets table.
import Foundation

@main
struct MotionCheck {
    static func main() {
        var failures: [String] = []
        var settle: [MotionRole: Double] = [:]

        print("role        response  damping  overshoot%        settle ms          verdict")
        for role in MotionRole.allCases {
            let spec = MotionTuning.spec(for: role)
            let target = MotionTargets.target(for: role)
            let result = SpringResponse.simulate(spec)
            settle[role] = result.settleSeconds
            let ok = result.meets(target)
            if !ok { failures.append("\(role)") }
            let name = "\(role)".padding(toLength: 11, withPad: " ", startingAt: 0)
            let numbers = String(
                format: "%8.3f %8.3f  %6.2f (%2.0f-%2.0f)  %7.1f (<= %.0f)  ",
                spec.response, spec.dampingFraction,
                result.overshootPercent, target.overshootMin, target.overshootMax,
                result.settleSeconds * 1000, target.settleMax * 1000
            )
            print(name + numbers + (ok ? "ok" : "MISS"))
        }

        if let close = settle[.close], let open = settle[.open], close >= open {
            failures.append("close must settle faster than open (\(close) >= \(open))")
        }
        let delay = MotionTuning.contentInDelay
        if !MotionTargets.contentDelayRange.contains(delay) {
            failures.append("content delay \(delay) outside \(MotionTargets.contentDelayRange)")
        }

        if failures.isEmpty {
            print("motion-check OK")
        } else {
            FileHandle.standardError.write(Data("motion-check FAILED: \(failures.joined(separator: ", "))\n".utf8))
            exit(1)
        }
    }
}
