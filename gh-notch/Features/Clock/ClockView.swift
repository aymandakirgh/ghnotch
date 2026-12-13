import SwiftUI

/// Compact time + date display for the expanded panel.
struct ClockView: View {
    @Bindable var model: ClockModel

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(model.timeText)
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(NotchPalette.textPrimary)
                .layoutProbe("status.clock", font: ProbeFont(size: 28, weight: .semibold, rounded: true))
            Text(model.dateText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(NotchPalette.textSecondary)
                .lineLimit(1)
                .layoutProbe("status.date", font: ProbeFont(size: 11, weight: .medium))
        }
    }
}

#Preview {
    ClockView(model: ClockModel())
        .padding()
        .background(Color.black)
}
