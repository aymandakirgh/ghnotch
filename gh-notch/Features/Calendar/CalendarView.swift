import AppKit
import SwiftUI

/// Compact next-event indicator for the collapsed bar: a calendar glyph plus the
/// compact countdown (e.g. "15m", "now"). Sized to its content.
struct CalendarChip: View {
    let event: CalendarEvent
    let now: Date

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NotchSpacing.xs) {
            Image(systemName: "calendar")
                .font(.system(size: NotchType.Symbol.small))
                .foregroundStyle(NotchPalette.textSecondary)
                .centredOnCaps(.menuBar)
            Text(CalendarFormatting.compact(for: event, now: now))
                .notchType(.menuBar)
                .foregroundStyle(NotchPalette.textPrimary)
                .lineLimit(1)
        }
        .fixedSize()
    }
}

/// Today's agenda for the expanded panel, with graceful empty / denied /
/// not-determined states. Reads everything from `CalendarModel`; `now` is passed
/// in (the ticking clock) so relative labels stay current.
struct CalendarAgendaView: View {
    @Bindable var model: CalendarModel
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: NotchSpacing.header) {
            Text("Today")
                .notchType(.label)
                .textCase(.uppercase)
                .tracking(NotchType.headerTracking)
                .foregroundStyle(NotchPalette.textSecondary)
                .layoutProbe("cal.header", role: .label)
                .textBoxTrim(.label, top: true, bottom: true)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch model.permission {
        case .granted:
            if model.agenda.isEmpty {
                hint("No events today")
            } else {
                // The trim is outside the scroll view so the clip still holds the whole line.
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: NotchSpacing.row) {
                        ForEach(Array(model.agenda.enumerated()), id: \.element.id) { index, event in
                            row(event).layoutProbe("cal.row.\(index)", kind: .symbol)
                        }
                    }
                }
                .frame(maxHeight: Self.maxAgendaHeight)
                .textBoxTrim(.callout, top: true, bottom: true, fromFont: true)
            }
        case .notDetermined:
            hint("Checking your calendar…")
        case .denied:
            denied
        }
    }

    private func row(_ event: CalendarEvent) -> some View {
        let ended = !event.isAllDay && now >= event.end
        return HStack(alignment: .firstTextBaseline, spacing: NotchSpacing.inline) {
            Text(timeLabel(event))
                .notchType(.caption)
                .foregroundStyle(NotchPalette.textSecondary)
                .frame(width: Self.timeColumn, alignment: .leading)
            Text(event.title)
                .notchType(.callout)
                .foregroundStyle(NotchPalette.textPrimary)
                .lineLimit(1)
            Spacer(minLength: NotchSpacing.s)
            Text(CalendarFormatting.relative(for: event, now: now))
                .notchType(.micro)
                .foregroundStyle(NotchPalette.textTertiary)
        }
        .opacity(ended ? 0.5 : 1)
    }

    private func timeLabel(_ event: CalendarEvent) -> String {
        event.isAllDay
            ? "all day"
            : CalendarFormatting.time(event.start, locale: .current, timeZone: .current)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .notchType(.callout)
            .foregroundStyle(NotchPalette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutProbe("cal.hint", role: .callout)
            .textBoxTrim(.callout, top: true, bottom: true)
    }

    /// Fixed so the titles share one column; holds "12:59 PM" in `caption`.
    private static let timeColumn: CGFloat = 58
    private static let maxAgendaHeight: CGFloat = 72

    private var denied: some View {
        VStack(alignment: .leading, spacing: NotchSpacing.xs) {
            Text("Calendar access is off")
                .notchType(.callout)
                .foregroundStyle(NotchPalette.textSecondary)
                .textBoxTrim(.callout, top: true)
            Button("Enable in System Settings…") { openCalendarSettings() }
                .notchType(.caption)
                .buttonStyle(.link)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func openCalendarSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }
}

#Preview {
    let now = Date()
    let model = CalendarModel(
        service: FakeCalendarService(authorization: .granted, events: [
            CalendarEvent(id: "1", title: "Standup", start: now.addingTimeInterval(-1800),
                          end: now.addingTimeInterval(-900), isAllDay: false),
            CalendarEvent(id: "2", title: "Design review", start: now.addingTimeInterval(900),
                          end: now.addingTimeInterval(4500), isAllDay: false)
        ]),
        now: { now }
    )
    return CalendarAgendaView(model: model, now: now)
        .task { await model.refresh() }
        .frame(width: 340)
        .padding()
        .background(Color.black)
}
