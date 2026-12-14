import SwiftData
import SwiftUI

/// The year at a glance: which days you trained, which scheduled days you let slide, which days were
/// never training days at all.
///
/// The distinction between *missed* and *rest* is the whole point. A calendar that only shows what
/// you did makes every gap look like a failure, and a program with four training days a week is
/// mostly gaps by design.
enum DayStatus: Equatable {
    /// You trained. `intensity` is 0…1 within the month, for the shading ramp.
    case trained(sets: Int, intensity: Double)
    /// A scheduled, non-bonus training day, in the past, with nothing logged.
    case missed
    /// Not a training day — or a bonus day, which is skippable by design.
    case rest
    /// Hasn't happened yet.
    case upcoming
}

/// Pure: no SwiftData, no views. The rules for what a day *means* are worth testing on their own.
enum TrainingCalendar {

    /// Classifies every day of `month`.
    ///
    /// - Parameters:
    ///   - sessionsByDay: completed sessions, keyed by the start of their day.
    ///   - scheduledWeekdays: weekdays that carry a non-bonus routine. Bonus days can't be "missed".
    ///   - today: injected so this is testable without freezing the clock.
    static func statuses(
        month: Date,
        sessionsByDay: [Date: [WorkoutSession]],
        scheduledWeekdays: Set<Weekday>,
        today: Date,
        calendar: Calendar = .current
    ) -> [Date: DayStatus] {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [:] }
        let startOfToday = calendar.startOfDay(for: today)

        // The shading ramp is normalised *within the month*, so a light month still reads as a
        // gradient instead of a flat block of the palest step.
        let setCounts = sessionsByDay.values.map { sessions in
            sessions.reduce(0) { $0 + $1.completedSetCount }
        }
        let peak = Double(setCounts.max() ?? 0)

        var result: [Date: DayStatus] = [:]
        var cursor = calendar.startOfDay(for: interval.start)

        while cursor < interval.end {
            defer { cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? interval.end }

            if let sessions = sessionsByDay[cursor], !sessions.isEmpty {
                let sets = sessions.reduce(0) { $0 + $1.completedSetCount }
                let intensity = peak > 0 ? min(1, Double(sets) / peak) : 1
                result[cursor] = .trained(sets: sets, intensity: intensity)
                continue
            }

            if cursor > startOfToday {
                result[cursor] = .upcoming
                continue
            }

            let weekday = Weekday(rawValue: calendar.component(.weekday, from: cursor)) ?? .monday
            // Today itself isn't a missed day until it's over — you might still train tonight.
            let isPast = cursor < startOfToday
            result[cursor] = (isPast && scheduledWeekdays.contains(weekday)) ? .missed : .rest
        }

        return result
    }

    /// The month's days laid out in week rows, Sunday-first, padded with nils so the columns line up.
    static func weeks(of month: Date, calendar: Calendar = .current) -> [[Date?]] {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }

        var days: [Date?] = []
        let firstWeekday = calendar.component(.weekday, from: interval.start)
        days.append(contentsOf: Array(repeating: nil, count: firstWeekday - 1))

        var cursor = calendar.startOfDay(for: interval.start)
        while cursor < interval.end {
            days.append(cursor)
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? interval.end
        }
        while days.count % 7 != 0 { days.append(nil) }

        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0 ..< $0 + 7]) }
    }
}
