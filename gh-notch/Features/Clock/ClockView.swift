import SwiftUI

/// Compact time + date display for the expanded panel. The day period ("PM") is a smaller
/// run on the same baseline, on whichever side the locale puts it.
struct ClockView: View {
    @Bindable var model: ClockModel

    var body: some View {
        VStack(alignment: .leading, spacing: NotchSpacing.line) {
            time
            Text(model.dateText)
                .notchType(.caption)
                .foregroundStyle(NotchPalette.textSecondary)
                .lineLimit(1)
                .layoutProbe("status.date", role: .caption)
                .textBoxTrim(.caption, bottom: true)
        }
    }

    @ViewBuilder private var time: some View {
        let parts = model.timeParts
        HStack(alignment: .firstTextBaseline, spacing: NotchSpacing.xxs) {
            if let period = parts.period, parts.periodFirst { periodText(period) }
            Text(parts.periodFirst ? parts.trailing : parts.leading)
                .notchType(.display)
                .foregroundStyle(NotchPalette.textPrimary)
                .layoutProbe("status.clock", role: .display)
            if let period = parts.period, !parts.periodFirst { periodText(period) }
        }
        .textBoxTrim(.display, top: true)
    }

    private func periodText(_ period: String) -> some View {
        Text(period)
            .notchType(.caption)
            .foregroundStyle(NotchPalette.textSecondary)
    }
}

#Preview {
    ClockView(model: ClockModel())
        .padding()
        .background(Color.black)
}
