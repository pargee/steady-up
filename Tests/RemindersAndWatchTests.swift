import Foundation
import Testing

@testable import WorkoutTracker

/// A reminder you learn to swipe away is worse than none, and a Watch workout linked to the wrong
/// session is worse than no heart rate at all. Both of these are about restraint.
@MainActor
struct RemindersAndWatchTests {

    // MARK: Reminders

    private let week: [NotificationPlanner.Plan] = [
        .init(weekday: .monday, focusLabel: "Upper A — horizontal push/pull", isBonus: false),
        .init(weekday: .tuesday, focusLabel: "Lower A", isBonus: false),
        .init(weekday: .wednesday, focusLabel: "Arms & core", isBonus: true),
        .init(weekday: .thursday, focusLabel: "Upper B", isBonus: false),
        .init(weekday: .friday, focusLabel: "Lower B", isBonus: false),
        .init(weekday: .saturday, focusLabel: "Conditioning", isBonus: true)
    ]

    @Test("A bonus day can't nag you — it's optional by design")
    func bonusDaysAreSilentByDefault() {
        let reminders = NotificationPlanner.reminders(for: week, hour: 17, minute: 30, includeBonusDays: false)

        #expect(reminders.count == 4)
        #expect(!reminders.contains { $0.weekday == .wednesday })
        #expect(!reminders.contains { $0.weekday == .saturday })
        // Sunday isn't in the schedule at all, so it can't produce a reminder.
        #expect(!reminders.contains { $0.weekday == .sunday })
    }

    @Test("Opting in to bonus days says they're optional rather than pretending they're not")
    func bonusDaysOptIn() throws {
        let reminders = NotificationPlanner.reminders(for: week, hour: 8, minute: 0, includeBonusDays: true)
        #expect(reminders.count == 6)

        let wednesday = try #require(reminders.first { $0.weekday == .wednesday })
        #expect(wednesday.title.hasPrefix("Bonus:"))
        #expect(wednesday.body.contains("Optional"))
    }

    @Test("Reminders carry stable ids, so rescheduling replaces instead of stacking")
    func idsAreStable() {
        let first = NotificationPlanner.reminders(for: week, hour: 17, minute: 30, includeBonusDays: false)
        let second = NotificationPlanner.reminders(for: week, hour: 6, minute: 15, includeBonusDays: false)

        #expect(first.map(\.id) == second.map(\.id))
        #expect(second.allSatisfy { $0.hour == 6 && $0.minute == 15 })
    }

    @Test("The level-up notice only exists when something actually went up")
    func levelUpOnlyWhenEarned() {
        #expect(NotificationPlanner.levelUpBody([]) == nil)
        #expect(NotificationPlanner.levelUpBody(["Bench +5 lb"]) == "Bench +5 lb — you earned it.")
        #expect(NotificationPlanner.levelUpBody(["Bench +5 lb", "Row +5 lb"])?.contains("and") == true)

        let many = NotificationPlanner.levelUpBody(["Bench +5", "Row +5", "Curl +5", "Press +5"])
        #expect(many?.contains("2 more") == true)
    }

    // MARK: Watch matching

    private func date(_ hour: Int, _ minute: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 7, day: 13, hour: hour, minute: minute))!
    }

    /// You start the Watch in the locker room and the app at the first dumbbell. Clocks disagree;
    /// the link has to survive that.
    @Test("A Watch workout that mostly overlaps the session is the session")
    func overlappingWatchWorkoutMatches() throws {
        let candidate = WorkoutMatcher.Candidate(
            id: UUID(),
            start: date(17, 25),          // started 5 min early
            end: date(18, 20),            // ended 5 min late
            isWatch: true,
            activeEnergy: 320,
            avgHeartRate: 118
        )

        let match = WorkoutMatcher.best(
            among: [candidate],
            sessionStart: date(17, 30),
            sessionEnd: date(18, 15)
        )
        #expect(match?.id == candidate.id)
    }

    /// The failure this prevents: attaching a stranger's heart rate to your session, with no way to
    /// notice you'd done it.
    @Test("A workout that merely brushes the session is refused")
    func weakOverlapIsRefused() {
        let walk = WorkoutMatcher.Candidate(
            id: UUID(),
            start: date(18, 5),           // a 15-min walk that clips the last 10 min
            end: date(18, 20),
            isWatch: true,
            activeEnergy: 60,
            avgHeartRate: 95
        )

        let match = WorkoutMatcher.best(
            among: [walk],
            sessionStart: date(17, 30),
            sessionEnd: date(18, 15)
        )
        #expect(match == nil)
    }

    @Test("Phone-written workouts are never matched — that's our own estimate looking back at us")
    func phoneWorkoutsAreIgnored() {
        let ourOwn = WorkoutMatcher.Candidate(
            id: UUID(),
            start: date(17, 30),
            end: date(18, 15),
            isWatch: false,               // written by us, from a MET model
            activeEnergy: 240,
            avgHeartRate: nil
        )

        #expect(WorkoutMatcher.best(
            among: [ourOwn],
            sessionStart: date(17, 30),
            sessionEnd: date(18, 15)
        ) == nil)
    }

    @Test("With two Watch workouts in the window, the one that covers the session wins")
    func bestOverlapWins() throws {
        let brief = WorkoutMatcher.Candidate(
            id: UUID(), start: date(17, 30), end: date(18, 0),
            isWatch: true, activeEnergy: 150, avgHeartRate: 110
        )
        let full = WorkoutMatcher.Candidate(
            id: UUID(), start: date(17, 28), end: date(18, 18),
            isWatch: true, activeEnergy: 330, avgHeartRate: 121
        )

        let match = WorkoutMatcher.best(
            among: [brief, full],
            sessionStart: date(17, 30),
            sessionEnd: date(18, 15)
        )
        #expect(match?.id == full.id)
    }
}
