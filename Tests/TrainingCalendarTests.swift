import Foundation
import SwiftData
import Testing

@testable import WorkoutTracker

/// The calendar's job is to tell three things apart: trained, missed, and never-a-training-day.
/// Getting that wrong makes a correctly-followed program look like a wall of failure.
@MainActor
struct TrainingCalendarTests {

    private let calendar = Calendar.current

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func session(on date: Date, sets: Int) -> WorkoutSession {
        let container = try! ModelContainer(
            for: AppSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        let session = WorkoutSession(date: date, routineName: "Upper A", focusLabel: "Upper A")
        context.insert(session)
        var logs: [SetLog] = []
        for index in 1...sets {
            let log = SetLog(session: session, setIndex: index, weight: 30, reps: 10)
            log.completedAt = date
            context.insert(log)
            log.session = session
            logs.append(log)
        }
        session.setLogs = logs
        session.endTime = date
        return session
    }

    /// July 2026: the 1st is a Wednesday. Mon/Thu are training days in this fixture.
    private let trainingDays: Set<Weekday> = [.monday, .thursday]

    @Test("A skipped Monday is missed; a Tuesday with nothing on it is just rest")
    func missedVersusRest() {
        let today = day(2026, 7, 31)
        let statuses = TrainingCalendar.statuses(
            month: day(2026, 7, 1),
            sessionsByDay: [:],
            scheduledWeekdays: trainingDays,
            today: today
        )

        #expect(statuses[day(2026, 7, 6)] == .missed)   // Monday, nothing logged
        #expect(statuses[day(2026, 7, 7)] == .rest)     // Tuesday, never a training day
    }

    @Test("Today isn't a missed day until it's over")
    func todayIsNotYetMissed() {
        let today = day(2026, 7, 6)   // a Monday, untrained — but the day isn't done
        let statuses = TrainingCalendar.statuses(
            month: day(2026, 7, 1),
            sessionsByDay: [:],
            scheduledWeekdays: trainingDays,
            today: today
        )

        #expect(statuses[today] == .rest)               // not .missed — you can still train tonight
        #expect(statuses[day(2026, 7, 13)] == .upcoming) // next Monday hasn't happened
    }

    @Test("Shading is normalised within the month, so a light month still reads as a gradient")
    func intensityIsRelativeToTheMonth() {
        let light = day(2026, 7, 2)
        let heavy = day(2026, 7, 9)
        let statuses = TrainingCalendar.statuses(
            month: day(2026, 7, 1),
            sessionsByDay: [
                light: [session(on: light, sets: 4)],
                heavy: [session(on: heavy, sets: 16)]
            ],
            scheduledWeekdays: trainingDays,
            today: day(2026, 7, 31)
        )

        guard case .trained(let lightSets, let lightIntensity) = statuses[light],
              case .trained(let heavySets, let heavyIntensity) = statuses[heavy]
        else {
            Issue.record("Both days should read as trained")
            return
        }

        #expect(lightSets == 4)
        #expect(heavySets == 16)
        #expect(heavyIntensity == 1.0)          // the month's peak anchors the dark end
        #expect(lightIntensity == 0.25)
        #expect(lightIntensity < heavyIntensity)
    }

    @Test("A training day you actually trained is never marked missed")
    func trainedBeatsScheduled() {
        let monday = day(2026, 7, 6)
        let statuses = TrainingCalendar.statuses(
            month: day(2026, 7, 1),
            sessionsByDay: [monday: [session(on: monday, sets: 12)]],
            scheduledWeekdays: trainingDays,
            today: day(2026, 7, 31)
        )

        #expect(statuses[monday] == .trained(sets: 12, intensity: 1.0))
    }

    @Test("Weeks line up under their weekday columns")
    func weeksArePaddedToTheGrid() {
        let weeks = TrainingCalendar.weeks(of: day(2026, 7, 1))

        #expect(weeks.allSatisfy { $0.count == 7 })
        // July 2026 starts on a Wednesday: three leading blanks (Sun, Mon, Tue).
        #expect(weeks[0][0] == nil)
        #expect(weeks[0][1] == nil)
        #expect(weeks[0][2] == nil)
        #expect(weeks[0][3] == day(2026, 7, 1))
        #expect(weeks.flatMap { $0 }.compactMap { $0 }.count == 31)
    }
}
