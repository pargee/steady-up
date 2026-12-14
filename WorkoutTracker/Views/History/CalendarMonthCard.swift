import SwiftData
import SwiftUI

/// One month as a grid of days. Shading is a single-hue ramp keyed to how much work you did that
/// day — magnitude, so one hue getting darker, never a rainbow.
///
/// Missed days are a *ring*, not a colour: identity never rests on colour alone, and the app already
/// spends red/amber/green on set difficulty, where they mean something else entirely.
struct CalendarMonthCard: View {
    let month: Date
    let statuses: [Date: DayStatus]
    let sessionsByDay: [Date: [WorkoutSession]]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)
    private var weekdaySymbols: [String] { Calendar.current.veryShortStandaloneWeekdaySymbols }

    private var trainedCount: Int {
        statuses.values.filter { if case .trained = $0 { return true } else { return false } }.count
    }
    private var missedCount: Int {
        statuses.values.filter { $0 == .missed }.count
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: month.formatted(.dateTime.month(.wide).year())) {
                    HStack(spacing: 8) {
                        Text("\(trainedCount) trained")
                            .font(Theme.rounded(12, weight: .bold))
                            .foregroundStyle(.secondary)
                        if missedCount > 0 {
                            Text("\(missedCount) missed")
                                .font(Theme.rounded(12, weight: .bold))
                                .foregroundStyle(Theme.missed)
                        }
                    }
                }

                LazyVGrid(columns: columns, spacing: 5) {
                    ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                        Text(symbol)
                            .font(Theme.rounded(10, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                }

                ForEach(Array(TrainingCalendar.weeks(of: month).enumerated()), id: \.offset) { _, week in
                    LazyVGrid(columns: columns, spacing: 5) {
                        ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                            if let day {
                                dayCell(day)
                            } else {
                                Color.clear.frame(height: 34)
                            }
                        }
                    }
                }

                CalendarLegend()
            }
        }
    }

    @ViewBuilder
    private func dayCell(_ day: Date) -> some View {
        let status = statuses[day] ?? .rest
        let session = sessionsByDay[day]?.first

        if let session {
            NavigationLink { SessionDetailView(session: session) } label: {
                DayCell(day: day, status: status)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("calendar-day-\(day.formatted(.iso8601.year().month().day()))")
        } else {
            DayCell(day: day, status: status)
        }
    }
}

private struct DayCell: View {
    let day: Date
    let status: DayStatus

    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7)
                .fill(fill)
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(stroke, lineWidth: status == .missed ? 1.5 : 1)
                }

            Text(day.formatted(.dateTime.day()))
                .font(Theme.numeral(12, weight: isToday ? .heavy : .semibold))
                .foregroundStyle(textTint)
        }
        .frame(height: 34)
        .accessibilityLabel(accessibilityText)
    }

    /// A single hue, getting darker with the work done. Magnitude, not identity.
    private var fill: Color {
        switch status {
        case .trained(_, let intensity):
            // Floor the ramp so the lightest session is still unmistakably "trained".
            return Theme.accent.opacity(0.32 + 0.68 * intensity)
        case .missed:
            return Theme.missed.opacity(0.08)
        case .rest:
            return Theme.well
        case .upcoming:
            return Theme.well.opacity(0.4)
        }
    }

    private var stroke: Color {
        switch status {
        case .missed: return Theme.missed.opacity(0.55)
        case .rest, .upcoming: return isToday ? Theme.accent.opacity(0.7) : .clear
        case .trained: return isToday ? .primary.opacity(0.5) : .clear
        }
    }

    private var textTint: Color {
        switch status {
        case .trained(_, let intensity):
            // The dark end of the ramp needs light ink on it to stay legible.
            return intensity > 0.45 ? .white : .primary
        case .missed: return Theme.missed
        case .rest: return .secondary
        case .upcoming: return Color.primary.opacity(0.25)
        }
    }

    private var accessibilityText: String {
        let date = day.formatted(.dateTime.month().day())
        switch status {
        case .trained(let sets, _): return "\(date): trained, \(sets) sets"
        case .missed: return "\(date): scheduled workout missed"
        case .rest: return "\(date): rest day"
        case .upcoming: return "\(date): upcoming"
        }
    }
}

/// Two series on screen, so a legend is always present — colour never carries meaning by itself.
private struct CalendarLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            item(fill: Theme.accent.opacity(0.85), stroke: .clear, label: "Trained")
            item(fill: Theme.missed.opacity(0.08), stroke: Theme.missed.opacity(0.55), label: "Missed")
            item(fill: Theme.well, stroke: .clear, label: "Rest")

            Spacer(minLength: 0)

            HStack(spacing: 3) {
                Text("Less")
                    .font(Theme.rounded(10, weight: .medium))
                    .foregroundStyle(.tertiary)
                ForEach([0.32, 0.55, 0.78, 1.0], id: \.self) { step in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Theme.accent.opacity(step))
                        .frame(width: 9, height: 9)
                }
                Text("More")
                    .font(Theme.rounded(10, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.top, 2)
    }

    private func item(fill: Color, stroke: Color, label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3)
                .fill(fill)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(stroke, lineWidth: 1))
                .frame(width: 10, height: 10)
            Text(label)
                .font(Theme.rounded(10, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}
