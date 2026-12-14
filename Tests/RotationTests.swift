import Foundation
import SwiftData
import Testing

@testable import WorkoutTracker

/// The rotation is the heart of "days are just a recommendation": you advance through the workouts
/// in order, a missed day skips nothing, and a one-off pick doesn't move your place.
@MainActor
struct RotationTests {

    private func seededContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: AppSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        SeedImporter.importIfNeeded(context: context, bundle: .main)
        return context
    }

    private func schedule(_ context: ModelContext) throws -> WeeklySchedule {
        try #require(try context.fetch(FetchDescriptor<WeeklySchedule>()).first)
    }

    @Test("The two rotations are the core split and the bonus sessions, in program order")
    func rotationsAreOrdered() throws {
        let schedule = try schedule(try seededContext())

        #expect(schedule.workoutRotation.map(\.focusLabel) == [
            "Upper A — horizontal push/pull",
            "Lower A — quad emphasis",
            "Upper B — vertical push/pull",
            "Lower B — posterior/hamstring"
        ])
        #expect(schedule.bonusRotation.count == 2)
        #expect(schedule.workoutWeekdays == [.monday, .tuesday, .thursday, .friday])
    }

    @Test("Completing the recommended workout steps to the next one")
    func completingRecommendedAdvances() throws {
        let schedule = try schedule(try seededContext())
        #expect(schedule.recommendedWorkout?.focusLabel == "Upper A — horizontal push/pull")

        schedule.advance(afterCompletedFocus: "Upper A — horizontal push/pull")
        #expect(schedule.recommendedWorkout?.focusLabel == "Lower A — quad emphasis")
    }

    @Test("A one-off — finishing a workout that isn't the recommended one — holds your place")
    func oneOffDoesNotAdvance() throws {
        let schedule = try schedule(try seededContext())
        // Rotation is on Upper A; you deliberately do Upper B instead.
        schedule.advance(afterCompletedFocus: "Upper B — vertical push/pull")
        #expect(schedule.recommendedWorkout?.focusLabel == "Upper A — horizontal push/pull")
        #expect(schedule.workoutRotationIndex == 0)
    }

    @Test("A missed day advances nothing — the same workout is waiting next time")
    func missedDayKeepsTheSameWorkout() throws {
        let schedule = try schedule(try seededContext())
        let before = schedule.recommendedWorkout?.focusLabel
        // No completion happens at all.
        #expect(schedule.recommendedWorkout?.focusLabel == before)
        #expect(schedule.workoutRotationIndex == 0)
    }

    @Test("Bonus and core rotations advance independently")
    func bonusRotationIsSeparate() throws {
        let schedule = try schedule(try seededContext())
        let firstBonus = try #require(schedule.recommendedBonus?.focusLabel)

        schedule.advance(afterCompletedFocus: firstBonus)
        #expect(schedule.bonusRotationIndex == 1)
        #expect(schedule.workoutRotationIndex == 0)                       // core untouched
        #expect(schedule.recommendedBonus?.focusLabel != firstBonus)
    }

    @Test("The rotation wraps after the last workout")
    func rotationWraps() throws {
        let schedule = try schedule(try seededContext())
        for entry in schedule.workoutRotation {
            schedule.advance(afterCompletedFocus: entry.focusLabel)
        }
        // Four completions through a four-workout ring lands back at the start.
        #expect(schedule.recommendedWorkout?.focusLabel == "Upper A — horizontal push/pull")
    }

    @Test("A weekday's recommendation honours its type")
    func recommendationFollowsDayType() throws {
        let context = try seededContext()
        let schedule = try schedule(context)

        // Sunday is rest — nothing recommended.
        #expect(schedule.recommended(for: .sunday) == nil)
        // Monday is a workout day — the core head.
        #expect(schedule.recommended(for: .monday)?.focusLabel == "Upper A — horizontal push/pull")

        // Re-flag Monday as rest; now it recommends nothing, and it drops out of workout weekdays.
        try #require(schedule.day(for: .monday)).dayType = .rest
        #expect(schedule.recommended(for: .monday) == nil)
        #expect(!schedule.workoutWeekdays.contains(.monday))
    }

    @Test("dayType falls back to the seeded shape when unset")
    func dayTypeFallback() throws {
        let context = try seededContext()
        let monday = try #require(try schedule(context).day(for: .monday))

        monday.dayTypeRaw = ""                         // simulate a pre-feature store
        #expect(monday.dayType == .workout)            // derived from non-bonus, non-empty
        let sunday = try #require(try schedule(context).day(for: .sunday))
        sunday.dayTypeRaw = ""
        #expect(sunday.dayType == .rest)               // derived from empty routine
    }

    @Test("Finishing the recommended workout advances the rotation end-to-end")
    func finishAdvancesThroughWorkoutService() throws {
        let context = try seededContext()
        let schedule = try schedule(context)
        let recommended = try #require(schedule.recommendedWorkout)
        let routine = try #require(recommended.routineFull)

        let session = WorkoutService.startSession(
            routine: routine, focusLabel: recommended.focusLabel, variant: .full, context: context
        )
        for setLog in (session.setLogs ?? []).prefix(3) {
            setLog.weight = 30; setLog.reps = 10; setLog.isCalibration = false
            WorkoutService.log(setLog, context: context)
        }
        WorkoutService.finish(session, context: context)

        #expect(schedule.workoutRotationIndex == 1)
        #expect(schedule.recommendedWorkout?.focusLabel == "Lower A — quad emphasis")
    }
}
