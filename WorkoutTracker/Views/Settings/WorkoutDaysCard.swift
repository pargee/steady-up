import SwiftData
import SwiftUI

/// Flag which weekdays are workout days, which are bonus, and which are rest.
///
/// This is the "days are just a recommendation" setting: it decides the *shape* of your week — when
/// a missed day counts against you, when a reminder fires — without touching the workouts themselves,
/// which rotate in their own order regardless of the calendar.
struct WorkoutDaysCard: View {
    @Environment(\.modelContext) private var context
    @Query private var schedules: [WeeklySchedule]

    private var schedule: WeeklySchedule? { schedules.first(where: \.isActive) ?? schedules.first }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Workout days")

                Text("Workout days count toward your streak — miss one and it shows red. Bonus days are optional, rest days expect nothing. The workouts rotate in order no matter which days you pick.")
                    .font(Theme.rounded(12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let schedule {
                    VStack(spacing: 0) {
                        let days = schedule.orderedDays
                        ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                            WeekdayTypeRow(day: day) { newType in
                                day.dayType = newType
                                try? context.save()
                                Task { await NotificationService.rescheduleTrainingDays(context: context) }
                                Haptics.tick()
                            }
                            if index < days.count - 1 {
                                Divider().overlay(Theme.hairline)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct WeekdayTypeRow: View {
    let day: DayTemplate
    let onChange: (DayType) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(day.weekday.fullName)
                .font(Theme.rounded(15, weight: .semibold))

            Spacer(minLength: 0)

            Menu {
                ForEach(DayType.allCases, id: \.self) { type in
                    Button {
                        onChange(type)
                    } label: {
                        Label(type.label, systemImage: day.dayType == type ? "checkmark" : type.glyph)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: day.dayType.glyph)
                        .font(.system(size: 11, weight: .bold))
                    Text(day.dayType.label)
                        .font(Theme.rounded(13, weight: .bold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(tint)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(tint.opacity(0.12), in: .capsule)
            }
            .accessibilityIdentifier("daytype-\(day.weekday.shortName.lowercased())")
        }
        .padding(.vertical, 10)
    }

    private var tint: Color {
        switch day.dayType {
        case .workout: Theme.accent
        case .bonus: .orange
        case .rest: .secondary
        }
    }
}
