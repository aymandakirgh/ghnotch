import Foundation
import Observation

/// Observable clock: current time + localized date, ticking each second while
/// started. Injectable clock for tests.
@Observable
@MainActor
final class ClockModel {

    private(set) var now: Date

    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var timer: Timer?

    init(clock: @escaping () -> Date = Date.init) {
        self.clock = clock
        self.now = clock()
    }

    // No deinit cleanup: app-lifetime model, stop() tears down (see
    // CalendarModel for the strict-concurrency rationale).

    /// Begin ticking.
    func start() {
        guard timer == nil else { return }
        tick()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Stop ticking.
    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        now = clock()
    }

    var timeText: String { ClockModel.timeFormatter.string(from: now) }
    /// The time split around its day period ("PM", "午後"), which the expanded clock draws smaller.
    var timeParts: TimeParts {
        let formatter = ClockModel.timeFormatter
        return ClockModel.split(timeText, periodSymbols: [formatter.amSymbol, formatter.pmSymbol])
    }
    var dateText: String { ClockModel.dateFormatter.string(from: now) }

    /// `j` follows the user's 12 or 24 hour setting, the same way the agenda's times do
    /// (`CalendarFormatting.time`). `HH` forced 24 hours whatever the setting said.
    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        return formatter
    }()

    /// A formatted time around its day period: `leading` and `trailing` hold the digits that
    /// come before and after it, `period` is nil under a 24 hour clock.
    struct TimeParts: Equatable {
        var leading: String
        var period: String?
        var trailing: String

        /// Whether the period comes before the digits (ja_JP: "午後7:26").
        var periodFirst: Bool { period != nil && leading.isEmpty }
    }

    /// Splits `text` at the first of `periodSymbols` it contains, trimming the spaces around it.
    static func split(_ text: String, periodSymbols: [String]) -> TimeParts {
        for symbol in periodSymbols where !symbol.isEmpty {
            guard let range = text.range(of: symbol) else { continue }
            let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{202F}\u{00A0}"))
            return TimeParts(
                leading: String(text[..<range.lowerBound]).trimmingCharacters(in: trim),
                period: symbol,
                trailing: String(text[range.upperBound...]).trimmingCharacters(in: trim)
            )
        }
        return TimeParts(leading: text, period: nil, trailing: "")
    }

    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return formatter
    }()
}
