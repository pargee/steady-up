import SwiftData
import XCTest
@testable import WorkoutTracker

/// End to end through the store: log real sessions, and check the *next* session's sets come back
/// pre-filled with what you earned. This is the bit the user actually feels.
@MainActor
final class ProgressionFlowTests: XCTestCase {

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

    private func mondayRoutine() throws -> Routine {
        let schedule = try XCTUnwrap(try context.fetch(FetchDescriptor<WeeklySchedule>()).first)
        let monday = try XCTUnwrap(schedule.day(for: .monday))
        return try XCTUnwrap(monday.routineFull)
    }

    private func bench(in session: WorkoutSession) -> [SetLog] {
        (session.setLogs ?? [])
            .filter { $0.exercise?.seedID == "db-bench-press" }
            .sorted { $0.setIndex < $1.setIndex }
    }

    /// Regression: a hard FINAL set is normal fatigue, not a stall.
    ///
    /// `history()` fetches sets newest-first, and for a long time it handed each session's sets to
    /// the engine in that order — so `workingSets.first`, documented and intended as the *first*
    /// working set, was actually the *last* one. Every honest 3rd-set grind then read as "this load
    /// is too heavy" and progression jammed. Ordering by setIndex is what makes the rule real.
    func testHardFinalSetDoesNotStallProgression() throws {
        let session = WorkoutService.startSession(
            routine: try mondayRoutine(),
            focusLabel: "Upper A",
            variant: .full,
            context: context
        )

        let sets = bench(in: session)
        XCTAssertGreaterThanOrEqual(sets.count, 3)

        // Top of the range, clean, all the way through — but the last set was a grind, as it should be.
        for set in sets {
            set.weight = 30
            set.reps = 12
            set.tempoHeld = true
            set.isCalibration = false
            set.difficulty = (set.setIndex == sets.count) ? .hard : .moderate
            WorkoutService.log(set, context: context)
        }
        WorkoutService.finish(session, context: context)

        let exercise = try XCTUnwrap(sets.first?.exercise)
        let recommendation = ProgressionService.recommendation(for: exercise, context: context)

        XCTAssertEqual(
            recommendation.action, .consolidate,
            "A hard last set must not be read as the session's difficulty — that jams progression."
        )
    }

    /// Performs a whole session of bench at the given weight/reps and finishes it.
    @discardableResult
    private func performBenchSession(
        weight: Double,
        reps: Int,
        tempoHeld: Bool = true,
        difficulty: Difficulty = .moderate
    ) throws -> WorkoutSession {
        let session = WorkoutService.startSession(
            routine: try mondayRoutine(),
            focusLabel: "Upper A",
            variant: .full,
            context: context
        )

        for set in bench(in: session) {
            set.weight = weight
            set.reps = reps
            set.tempoHeld = tempoHeld
            set.difficulty = difficulty
            // A calibration set is excluded from progression, so a fresh exercise's first set must
            // not be the one carrying the working weight.
            set.isCalibration = false
            WorkoutService.log(set, context: context)
        }

        WorkoutService.finish(session, context: context)
        return session
    }

    /// The whole point: climb the reps, consolidate, and the app hands you the heavier dumbbell.
    func testEarningTheWeightPrefillsTheNextSession() throws {
        // First ever session: the sets must come pre-flagged for calibration.
        let first = WorkoutService.startSession(
            routine: try mondayRoutine(),
            focusLabel: "Upper A",
            variant: .full,
            context: context
        )
        XCTAssertTrue(bench(in: first)[0].isCalibration, "A first-ever exercise opens with a calibration set")
        XCTAssertEqual(bench(in: first)[0].reps, 8, "Calibration starts at the bottom of the range")
        WorkoutService.discard(first, context: context)

        // Two clean sessions at the top of the range.
        try performBenchSession(weight: 30, reps: 12)
        try performBenchSession(weight: 30, reps: 12)

        // The next session should hand us 35 lb, back at 8 reps.
        let next = WorkoutService.startSession(
            routine: try mondayRoutine(),
            focusLabel: "Upper A",
            variant: .full,
            context: context
        )
        let sets = bench(in: next)
        XCTAssertEqual(sets.first?.weight, 35, "Two clean sessions at 12 reps earns +5 lb")
        XCTAssertEqual(sets.first?.reps, 8, "...and reps reset to the bottom of the range")
        XCTAssertFalse(sets.first?.isCalibration ?? true, "Not a first-timer any more")
    }

    /// One clean session at the top is not enough — the app must NOT hand you a heavier dumbbell.
    func testOneSessionAtTheTopDoesNotAddWeight() throws {
        try performBenchSession(weight: 30, reps: 12)

        let next = WorkoutService.startSession(
            routine: try mondayRoutine(),
            focusLabel: "Upper A",
            variant: .full,
            context: context
        )
        XCTAssertEqual(bench(in: next).first?.weight, 30, "Weight must hold until it's consolidated")
        XCTAssertEqual(bench(in: next).first?.reps, 12, "Repeat the top of the range")
    }

    /// Rushed reps must not earn the weight, even at the top of the range twice.
    func testRushedRepsDoNotEarnTheWeight() throws {
        try performBenchSession(weight: 30, reps: 12)
        try performBenchSession(weight: 30, reps: 12, tempoHeld: false)

        let next = WorkoutService.startSession(
            routine: try mondayRoutine(),
            focusLabel: "Upper A",
            variant: .full,
            context: context
        )
        XCTAssertEqual(bench(in: next).first?.weight, 30, "The tempo gate has teeth")
    }

    /// Finishing a session caches the streak on ProgressionState, so it's ready for Phase 3 charts
    /// and the deload detector without a recompute.
    func testFinishingASessionCachesProgressionState() throws {
        try performBenchSession(weight: 30, reps: 12)

        let states = try context.fetch(FetchDescriptor<ProgressionState>())
        let benchState = try XCTUnwrap(states.first { $0.exercise?.seedID == "db-bench-press" })
        XCTAssertEqual(benchState.topRangeCleanStreak, 1)
        XCTAssertEqual(benchState.consecutiveHardSessions, 0)
        XCTAssertNotNil(benchState.lastRecommendationNote)
    }

    /// Two hard sessions running: the app backs you off instead of pushing.
    func testFatigueBrakeShowsUpInTheNextSession() throws {
        try performBenchSession(weight: 30, reps: 10, difficulty: .hard)
        try performBenchSession(weight: 30, reps: 10, difficulty: .hard)

        let next = WorkoutService.startSession(
            routine: try mondayRoutine(),
            focusLabel: "Upper A",
            variant: .full,
            context: context
        )
        XCTAssertEqual(bench(in: next).first?.reps, 9, "Shave a rep after two hard sessions")
        XCTAssertEqual(bench(in: next).first?.weight, 30, "And never add load into fatigue")
    }
}
