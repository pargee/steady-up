import SwiftData
import XCTest
@testable import WorkoutTracker

/// The guided plan is where supersets, rests and transitions are decided. Pure sequencing logic,
/// so it gets tested directly rather than through the UI.
@MainActor
final class GuidedPlanTests: XCTestCase {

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

    private func mondaySession(variant: SessionVariant = .full) throws -> WorkoutSession {
        let schedule = try XCTUnwrap(try context.fetch(FetchDescriptor<WeeklySchedule>()).first)
        let monday = try XCTUnwrap(schedule.day(for: .monday))
        let routine = try XCTUnwrap(monday.routine(for: variant))
        return WorkoutService.startSession(
            routine: routine,
            focusLabel: monday.focusLabel,
            variant: variant,
            context: context
        )
    }

    /// Flattens the plan into something readable: "set:Flat DB Bench Press", "gap:setRest(90)", …
    private func describe(_ guide: GuidedSession) -> [String] {
        guide.segments.map { segment in
            switch segment {
            case .set(let id):
                let name = guide.setLog(id)?.exercise?.name ?? "?"
                let index = guide.setLog(id)?.setIndex ?? 0
                return "set:\(name)#\(index)"
            case .gap(let kind, let seconds):
                return "gap:\(kind)(\(seconds))"
            }
        }
    }

    /// Every planned set must appear exactly once, in order.
    func testPlanCoversEverySet() throws {
        let session = try mondaySession()
        let guide = GuidedSession(session: session, context: context)

        // Monday Full: bench 3, row 3, incline 3, face pull 3, lateral 3, curl 3, triceps 3.
        XCTAssertEqual(guide.totalSets, 21)
        XCTAssertEqual(guide.totalSets, (session.setLogs ?? []).count)
    }

    /// A superset must run A1 → swap → A2 → rest, not A1 → rest → A2.
    /// Getting this wrong silently turns supersets into straight sets and blows the time budget.
    func testSupersetSwapsBetweenExercisesAndRestsAfterTheRound() throws {
        let session = try mondaySession()
        let guide = GuidedSession(session: session, context: context)
        let plan = describe(guide)

        // The Mon arm superset is DB Biceps Curl / Overhead DB Triceps Extension.
        let curlIndex = try XCTUnwrap(plan.firstIndex(of: "set:DB Biceps Curl#1"))

        XCTAssertEqual(plan[curlIndex + 1], "gap:supersetSwap(20)", "Should swap, not rest, inside a superset")
        XCTAssertEqual(plan[curlIndex + 2], "set:Overhead DB Triceps Extension#1")
        XCTAssertTrue(
            plan[curlIndex + 3].hasPrefix("gap:setRest"),
            "The full rest belongs after the round, got \(plan[curlIndex + 3])"
        )
        XCTAssertEqual(plan[curlIndex + 4], "set:DB Biceps Curl#2", "Round 2 should start the superset again")

        // One swap per round of each pair. Monday has three pairs × three rounds.
        XCTAssertEqual(plan.filter { $0 == "gap:supersetSwap(20)" }.count, 9)
    }

    /// The antagonist pairing is what keeps the session length sane without cutting a set:
    /// while you row, your chest recovers, so a 75s rest becomes a 20s swap.
    func testUpperDaysPairAntagonists() throws {
        let plan = describe(GuidedSession(session: try mondaySession(), context: context))

        let bench = try XCTUnwrap(plan.firstIndex(of: "set:Flat DB Bench Press#1"))
        XCTAssertEqual(plan[bench + 1], "gap:supersetSwap(20)", "Bench should pair straight into the row")
        XCTAssertEqual(plan[bench + 2], "set:One-Arm DB Row#1")

        let incline = try XCTUnwrap(plan.firstIndex(of: "set:DB Incline Press#1"))
        XCTAssertEqual(plan[incline + 1], "gap:supersetSwap(20)", "Incline should pair with the face pull")
        XCTAssertEqual(plan[incline + 2], "set:Band Face Pull#1")
    }

    /// Straight exercises rest between their own sets, and hand over with a transition.
    /// Lower-body compounds stay straight — squats and RDLs share fatigue, so pairing costs reps.
    func testStraightSetsRestThenTransitionIntoTheNextExercise() throws {
        let schedule = try XCTUnwrap(try context.fetch(FetchDescriptor<WeeklySchedule>()).first)
        let tuesday = try XCTUnwrap(schedule.day(for: .tuesday))
        let session = WorkoutService.startSession(
            routine: try XCTUnwrap(tuesday.routineFull),
            focusLabel: tuesday.focusLabel,
            variant: .full,
            context: context
        )
        let plan = describe(GuidedSession(session: session, context: context))

        XCTAssertEqual(plan[0], "set:Goblet Squat#1")
        XCTAssertEqual(plan[1], "gap:setRest(75)", "Goblet squat rests 75s between sets — it's not paired")
        XCTAssertEqual(plan[2], "set:Goblet Squat#2")

        // After its last set comes a transition sized by the NEXT exercise's setup.
        let last = try XCTUnwrap(plan.firstIndex(of: "set:Goblet Squat#3"))
        XCTAssertEqual(
            plan[last + 1],
            "gap:transition(75)",
            "Should transition into the Bulgarian Split Squat using that exercise's setup time"
        )
        XCTAssertEqual(plan[last + 2], "set:Bulgarian Split Squat#1")
    }

    /// The workout must not end on a rest — nothing follows it.
    func testPlanDoesNotEndWithAGap() throws {
        let session = try mondaySession()
        let guide = GuidedSession(session: session, context: context)
        let plan = try XCTUnwrap(describe(guide).last)
        XCTAssertTrue(plan.hasPrefix("set:"), "Plan ended on \(plan) — there's nothing to rest for")
    }

    /// Express has to be a genuinely short session — that's its whole reason to exist — and the
    /// estimate is what the UI now shows, so it has to stay honest.
    ///
    /// Note the Full day is ~45–50 min, NOT the "30 min" the original program doc claimed. That was
    /// never achievable: a 4s eccentric makes a bench rep ~7s, so 21 working sets is 25+ minutes of
    /// pure time-under-tension before a single rest. The app shows the computed number instead of
    /// repeating the nominal one.
    func testExpressIsAGenuinelyShortSession() throws {
        let full = try mondaySession(variant: .full)
        let fullMinutes = Double(GuidedSession.estimatedSeconds(for: full)) / 60

        let express = try mondaySession(variant: .express)
        let expressMinutes = Double(GuidedSession.estimatedSeconds(for: express)) / 60

        XCTAssertLessThan(expressMinutes, 20, "Express is \(Int(expressMinutes)) min — it exists to be quick")
        XCTAssertLessThan(
            expressMinutes, fullMinutes * 0.55,
            "Express (\(Int(expressMinutes)) min) should be roughly half of Full (\(Int(fullMinutes)) min)"
        )

        // Catch anyone cutting rest to nothing to chase a time target.
        XCTAssertGreaterThan(fullMinutes, 35, "Full dropped to \(Int(fullMinutes)) min — was rest gutted?")

        print("[budget] Mon Full ≈ \(String(format: "%.1f", fullMinutes)) min · Express ≈ \(String(format: "%.1f", expressMinutes)) min")
    }

    /// Express is supersetted throughout, which is what keeps it near 15 minutes.
    func testExpressIsFullySupersetted() throws {
        let session = try mondaySession(variant: .express)
        let guide = GuidedSession(session: session, context: context)
        let plan = describe(guide)

        XCTAssertEqual(guide.totalSets, 8, "Mon Express is 4 exercises × 2 sets")
        XCTAssertEqual(
            plan.filter { $0 == "gap:supersetSwap(20)" }.count, 4,
            "Two superset pairs × two rounds = four swaps"
        )
    }
}
