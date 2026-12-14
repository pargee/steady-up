import SwiftData
import XCTest
@testable import WorkoutTracker

/// Missing kit shouldn't cost you the session. Swapping and skipping are decisions about *today* —
/// the program itself is untouched.
@MainActor
final class SwapAndSkipTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        container = try ModelContainer(
            for: AppSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = container.mainContext
        SeedImporter.importIfNeeded(context: context, bundle: .main)
    }

    private func mondaySession() throws -> WorkoutSession {
        let schedule = try XCTUnwrap(try context.fetch(FetchDescriptor<WeeklySchedule>()).first)
        let monday = try XCTUnwrap(schedule.day(for: .monday))
        return WorkoutService.startSession(
            routine: try XCTUnwrap(monday.routineFull),
            focusLabel: monday.focusLabel,
            variant: .full,
            context: context
        )
    }

    private func exercise(_ seedID: String) throws -> Exercise {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Exercise>()).first { $0.seedID == seedID })
    }

    private func planNames(_ session: WorkoutSession) -> [String] {
        GuidedSession.plan(for: session).compactMap { segment in
            guard case .set(let id) = segment else { return nil }
            return (session.setLogs ?? []).first { $0.id == id }?.exercise?.name
        }
    }

    // MARK: Skip

    /// No bands: drop the face pull for today and the rest of the workout is untouched.
    func testSkippingAnExerciseRemovesItFromTheWorkout() throws {
        let session = try mondaySession()
        let facePull = try exercise("band-face-pull")

        XCTAssertTrue(planNames(session).contains("Band Face Pull"))
        let setsBefore = (session.setLogs ?? []).count

        WorkoutService.skipExercise(facePull, in: session, context: context)

        XCTAssertFalse(planNames(session).contains("Band Face Pull"), "Skipped exercise still in the plan")
        XCTAssertEqual((session.setLogs ?? []).count, setsBefore - 3, "Its 3 sets should be gone")
        XCTAssertTrue(planNames(session).contains("Flat DB Bench Press"), "Everything else survives")
    }

    /// Skipping must never rewrite history — sets you already did stay done.
    func testSkippingKeepsSetsYouAlreadyLogged() throws {
        let session = try mondaySession()
        let facePull = try exercise("band-face-pull")

        let sets = (session.setLogs ?? []).filter { $0.exercise?.id == facePull.id }
        sets[0].weight = 0
        sets[0].loadValue = 2
        sets[0].reps = 15
        WorkoutService.log(sets[0], context: context)

        WorkoutService.skipExercise(facePull, in: session, context: context)

        let remaining = (session.setLogs ?? []).filter { $0.exercise?.id == facePull.id }
        XCTAssertEqual(remaining.count, 1, "The logged set stays; only the pending ones go")
        XCTAssertTrue(remaining[0].isCompleted)
    }

    /// The program is not edited by a decision about today.
    func testSkippingDoesNotChangeTheRoutine() throws {
        let session = try mondaySession()
        WorkoutService.skipExercise(try exercise("band-face-pull"), in: session, context: context)

        let schedule = try XCTUnwrap(try context.fetch(FetchDescriptor<WeeklySchedule>()).first)
        let monday = try XCTUnwrap(schedule.day(for: .monday))
        let names = (monday.routineFull?.orderedExercises ?? []).map(\.displayName)
        XCTAssertTrue(names.contains("Band Face Pull"), "Next Monday it's back")
    }

    // MARK: Warm-up

    /// The warm-up belongs to a WORKOUT, not to a date. It used to be stored per calendar day, so a
    /// second session the same afternoon opened claiming you'd already warmed up — for a warm-up you
    /// hadn't done.
    func testWarmupIsPerSessionNotPerDay() throws {
        let first = try mondaySession()
        XCTAssertFalse(first.warmupDone, "A new session starts un-warmed-up")

        first.warmupDone = true
        try context.save()
        WorkoutService.finish(first, context: context)

        // Same day, brand-new session.
        let second = try mondaySession()
        XCTAssertFalse(
            second.warmupDone,
            "A second workout on the same day needs its own warm-up"
        )
        XCTAssertTrue(first.warmupDone, "...and the first one's stays recorded")
    }

    // MARK: Swap

    /// The fallback PROGRAM.md already specifies: no bands, so the face pull becomes a
    /// chest-supported rear-delt raise — in the same slot, in the same superset.
    func testSwappingKeepsTheSlotAndTheSupersetPairing() throws {
        let session = try mondaySession()
        let facePull = try exercise("band-face-pull")
        let rearDelt = try exercise("db-rear-delt-raise")

        // Monday pairs the incline press with the face pull as superset B.
        let before = planNames(session)
        let inclineIndex = try XCTUnwrap(before.firstIndex(of: "DB Incline Press"))
        XCTAssertEqual(before[inclineIndex + 1], "Band Face Pull", "Fixture: they're paired")

        WorkoutService.swapExercise(facePull, to: rearDelt, in: session, context: context)

        let after = planNames(session)
        XCTAssertFalse(after.contains("Band Face Pull"))
        let newInclineIndex = try XCTUnwrap(after.firstIndex(of: "DB Incline Press"))
        XCTAssertEqual(
            after[newInclineIndex + 1], "Chest-Supported Rear-Delt Raise",
            "The replacement must inherit the slot AND the superset pairing"
        )
        XCTAssertEqual(after.count, before.count, "Same number of sets — nothing lost")
    }

    /// The suggested alternative is the one the program names, not a guess.
    func testTheSuggestedAlternativeIsTheOneTheProgramNames() throws {
        XCTAssertEqual(try exercise("band-face-pull").alternativeSeedIDs, ["db-rear-delt-raise"])
        XCTAssertEqual(try exercise("band-lat-pulldown").alternativeSeedIDs, ["db-pullover"])
        XCTAssertEqual(try exercise("banded-push-up").alternativeSeedIDs, ["db-incline-press"])
    }

    /// A swapped-in exercise carries its OWN history, not the one it replaced. It's a different
    /// movement — inheriting the face pull's numbers would be nonsense.
    func testSwappedExerciseGetsItsOwnRecommendation() throws {
        let session = try mondaySession()
        let facePull = try exercise("band-face-pull")
        let rearDelt = try exercise("db-rear-delt-raise")

        WorkoutService.swapExercise(facePull, to: rearDelt, in: session, context: context)

        let swapped = (session.setLogs ?? []).filter { $0.exercise?.id == rearDelt.id }
        XCTAssertEqual(swapped.count, 3)
        XCTAssertTrue(swapped.contains { $0.isCalibration }, "Never done it — so it calibrates")
        XCTAssertEqual(swapped.first?.reps, rearDelt.defaultRepRangeLow, "Its own rep range")
        XCTAssertEqual(swapped.first?.tempoActual, rearDelt.defaultTempo, "And its own tempo")
    }

    /// The estimate tracks the sets actually in the plan, so skipping shortens the session.
    func testSkippingShortensTheSessionEstimate() throws {
        let session = try mondaySession()
        let before = GuidedSession.estimatedSeconds(for: session)

        WorkoutService.skipExercise(try exercise("band-face-pull"), in: session, context: context)

        let after = GuidedSession.estimatedSeconds(for: session)
        XCTAssertLessThan(after, before, "Dropping 3 sets must shorten the workout")
        XCTAssertGreaterThan(after, 0)
    }

    /// The face-pull swap is deliberately time-neutral: the rear-delt raise carries the same tempo,
    /// rest and setup, so reaching for the fallback doesn't quietly blow your time budget. This
    /// pins that — if someone retunes one of them, they should have to think about the other.
    func testTheFacePullFallbackCostsTheSameTime() throws {
        let session = try mondaySession()
        let before = GuidedSession.estimatedSeconds(for: session)

        WorkoutService.swapExercise(
            try exercise("band-face-pull"),
            to: try exercise("db-rear-delt-raise"),
            in: session,
            context: context
        )

        XCTAssertEqual(
            GuidedSession.estimatedSeconds(for: session), before,
            "The no-bands fallback should cost the same time as the movement it replaces"
        )
    }
}
