import Foundation
import SwiftData
import Testing

@testable import WorkoutTracker

/// Two guarantees behind "pick a workout, not a day": whatever workout you pick is logged for the
/// day you actually do it (never backdated), and the automatic Watch re-link only reaches back a
/// few days.
@MainActor
struct WorkoutSelectionTests {

    private func seededContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: AppSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        SeedImporter.importIfNeeded(context: context, bundle: .main)
        return context
    }

    /// Doing a *different* day's workout still stamps the session with now — the calendar credits the
    /// day you trained, not the day the routine "belongs to". This is the whole reason we don't
    /// backdate: the physical timestamps have to stay real so the Apple Watch match keeps working.
    @Test("Picking a non-today workout logs it for today, not the day it's scheduled")
    func pickedWorkoutIsLoggedForToday() throws {
        let context = try seededContext()
        let schedule = try #require(try context.fetch(FetchDescriptor<WeeklySchedule>()).first)

        // Grab any non-rest day's routine and pretend we're doing it right now.
        let day = try #require(
            schedule.orderedDays.first { !$0.isRestDay && !($0.routineFull?.isEmpty ?? true) }
        )
        let routine = try #require(day.routineFull)

        let before = Date()
        let session = WorkoutService.startSession(
            routine: routine,
            focusLabel: day.focusLabel,
            variant: .full,
            context: context
        )

        #expect(Calendar.current.isDateInToday(session.date))
        #expect(session.focusLabel == day.focusLabel)
        let start = try #require(session.startTime)
        #expect(start >= before)
        // Physical time is now — exactly the window the Watch matcher searches.
        #expect(Calendar.current.isDateInToday(start))
    }

    /// A finished session with a real timestamp: builds the fixture the linker filters over.
    private func finishedSession(endedDaysAgo days: Int, linked: Bool, in context: ModelContext) -> WorkoutSession {
        let when = Calendar.current.date(byAdding: .day, value: -days, to: Date())!
        let session = WorkoutSession(date: when, routineName: "Upper A", focusLabel: "Upper A")
        session.startTime = when
        session.endTime = when.addingTimeInterval(45 * 60)
        if linked { session.linkedHealthWorkoutUUID = UUID().uuidString }
        let log = SetLog(session: session, setIndex: 1, weight: 30, reps: 10)
        log.completedAt = when
        context.insert(session)
        context.insert(log)
        log.session = session
        session.setLogs = [log]
        try? context.save()
        return session
    }

    @Test("The automatic Watch re-link only reaches back a few days")
    func recentLinkableSessionsAreScoped() throws {
        let context = try seededContext()

        finishedSession(endedDaysAgo: 0, linked: false, in: context)   // today, needs linking
        finishedSession(endedDaysAgo: 2, linked: false, in: context)   // in window
        finishedSession(endedDaysAgo: 10, linked: false, in: context)  // too old for the auto-sweep
        finishedSession(endedDaysAgo: 1, linked: true, in: context)    // already linked — skip

        let cutoff = Calendar.current.date(byAdding: .day, value: -3, to: Date())
        let recent = HealthKitService.linkableSessions(since: cutoff, context: context)
        #expect(recent.count == 2)

        // The manual Settings sweep passes no cutoff and reaches everything unlinked.
        let all = HealthKitService.linkableSessions(since: nil, context: context)
        #expect(all.count == 3)
    }
}
