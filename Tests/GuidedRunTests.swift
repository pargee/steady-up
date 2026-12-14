import SwiftData
import XCTest
@testable import WorkoutTracker

/// Steps the guided state machine one virtual second at a time. A whole workout runs in
/// milliseconds here, where driving it through the UI would take the full 30 minutes.
@MainActor
final class GuidedRunTests: XCTestCase {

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

    private func session(_ weekday: Weekday, _ variant: SessionVariant = .full) throws -> WorkoutSession {
        let schedule = try XCTUnwrap(try context.fetch(FetchDescriptor<WeeklySchedule>()).first)
        let day = try XCTUnwrap(schedule.day(for: weekday))
        let routine = try XCTUnwrap(day.routine(for: variant))
        return WorkoutService.startSession(
            routine: routine,
            focusLabel: day.focusLabel,
            variant: variant,
            context: context
        )
    }

    /// Runs the machine until `stop` is satisfied, returning every phase it passed through.
    @discardableResult
    private func run(
        _ guide: GuidedSession,
        maxTicks: Int = 20_000,
        until stop: (GuidedSession) -> Bool
    ) -> [GuidedSession.Phase] {
        var seen: [GuidedSession.Phase] = [guide.phase]
        var ticks = 0
        while !stop(guide), ticks < maxTicks {
            guide.tickForTesting()
            if guide.phase != seen.last { seen.append(guide.phase) }
            ticks += 1
        }
        XCTAssertLessThan(ticks, maxTicks, "State machine never reached the stop condition — it's stuck")
        return seen
    }

    /// Reps on a unilateral move run one side, switch, then the other — and the set isn't done
    /// until both sides are.
    func testUnilateralRunsLeftThenSwitchesToRight() throws {
        let session = try session(.monday)
        let guide = GuidedSession(session: session, context: context)

        var completions: [(UUID, Int)] = []
        guide.onSetCompleted = { completions.append(($0, $1)) }
        guide.primeForTesting()

        // Skip ahead to the One-Arm DB Row (unilateral, 8 reps/side, 10s side switch).
        run(guide) { $0.setLog($0.activeSetLogID)?.exercise?.seedID == "one-arm-db-row" }
        let rowSetsDoneBefore = completions.count

        // It must open on the LEFT.
        run(guide) { if case .rep = $0.phase { return true } else { return false } }
        guard case .rep(_, let total, let side, _, _) = guide.phase else {
            return XCTFail("Expected reps, got \(guide.phase)")
        }
        XCTAssertEqual(side, .left, "A unilateral set must start on one named side")
        XCTAssertEqual(total, 8, "Rep target is per side")

        // Work the left side; the switch must come before any right-side rep, and the set must
        // NOT have been logged yet — half a set is not a set.
        run(guide) { if case .sideSwitch = $0.phase { return true } else { return false } }
        guard case .sideSwitch(let remaining) = guide.phase else {
            return XCTFail("Never switched sides")
        }
        XCTAssertEqual(remaining, 10, "One-Arm DB Row gets a 10s side switch from the seed")
        XCTAssertEqual(completions.count, rowSetsDoneBefore, "Set was logged after only one side")

        // Then the right side, from rep 1.
        run(guide) { if case .rep = $0.phase { return true } else { return false } }
        guard case .rep(let index, _, let rightSide, _, _) = guide.phase else {
            return XCTFail("Never resumed reps after the switch")
        }
        XCTAssertEqual(rightSide, .right)
        XCTAssertEqual(index, 1, "The second side restarts the rep count")

        // Only now does the set complete.
        run(guide) { _ in completions.count > rowSetsDoneBefore }
        XCTAssertEqual(completions.last?.1, 8, "Should log the per-side rep count")
    }

    /// The rep reset is an unloaded beat between reps, and it must not appear where the seed says
    /// tension is continuous.
    func testRepResetHonoursThePerMovementSeed() throws {
        // Ab rollout re-sets every rep (3s). It's the last exercise on Tuesday.
        let tuesday = try session(.tuesday)
        let guide = GuidedSession(session: tuesday, context: context)
        guide.primeForTesting()

        run(guide) { $0.setLog($0.activeSetLogID)?.exercise?.seedID == "ab-rollout" }
        let phases = run(guide) { guide in
            if case .repReset = guide.phase { return true } else { return false }
        }

        guard case .repReset(let remaining) = guide.phase else {
            return XCTFail("Ab rollout should pause between reps")
        }
        XCTAssertEqual(remaining, 3, "Ab rollout gets a 3s reset")

        // A rep must be a DOWN → UP cycle before any reset — the reset is between reps, not inside one.
        let motions = phases.compactMap { phase -> GuidedSession.Motion? in
            if case .rep(_, _, _, let motion, _) = phase { return motion }
            return nil
        }
        XCTAssertEqual(motions.first, .down, "A rep starts with the eccentric")
        XCTAssertTrue(motions.contains(.up), "A rep must include the concentric before resetting")
    }

    /// Even a 4/0/2/0 gets a beat in the stretch. A zero bottom pause means "don't hold it", not
    /// "reverse instantly" — snapping out of the bottom is how you bounce a rep.
    func testEveryRepPausesInTheStretchEvenWithAZeroTempo() throws {
        let monday = try session(.monday)
        let guide = GuidedSession(session: monday, context: context)
        guide.primeForTesting()

        // Flat DB Bench Press is 4/0/2/0 — a literal zero bottom pause.
        let bench = try XCTUnwrap(guide.setLog(guide.activeSetLogID)?.exercise)
        XCTAssertEqual(bench.seedID, "db-bench-press")
        XCTAssertEqual(bench.defaultTempo.bottomPause, 0, "Fixture assumption: bench is 4/0/2/0")

        let phases = run(guide) { guide in
            if case .rep(_, _, _, .up, _) = guide.phase { return true } else { return false }
        }

        let motions = phases.compactMap { phase -> (GuidedSession.Motion, Int)? in
            if case .rep(_, _, _, let motion, let remaining) = phase { return (motion, remaining) }
            return nil
        }

        // The order must be DOWN → HOLD → UP, never DOWN → UP.
        XCTAssertEqual(motions.first?.0, .down)
        let hold = try XCTUnwrap(motions.first { $0.0 == .bottomHold }, "No turnaround beat in the stretch")
        XCTAssertEqual(hold.1, GuidedSession.minimumTurnaroundSeconds, "Turnaround should be the 1s minimum")

        let holdIndex = try XCTUnwrap(motions.firstIndex { $0.0 == .bottomHold })
        let upIndex = try XCTUnwrap(motions.firstIndex { $0.0 == .up })
        XCTAssertLessThan(holdIndex, upIndex, "The pause must come before the concentric")
    }

    /// A prescribed hold is longer than the minimum and must not be shortened to it.
    func testPrescribedBottomHoldIsNotClampedToTheMinimum() throws {
        // DB RDL is 4/1/2/0 — a real 1s hold in the stretch. Bulgarian split squat too.
        let tuesday = try session(.tuesday)
        let guide = GuidedSession(session: tuesday, context: context)
        guide.primeForTesting()

        run(guide) { $0.setLog($0.activeSetLogID)?.exercise?.seedID == "db-rdl" }
        let rdl = try XCTUnwrap(guide.setLog(guide.activeSetLogID)?.exercise)
        XCTAssertEqual(rdl.defaultTempo.bottomPause, 1, "Fixture assumption: RDL is 4/1/2/0")

        run(guide) { guide in
            if case .rep(_, _, _, .bottomHold, _) = guide.phase { return true } else { return false }
        }
        guard case .rep(_, _, _, .bottomHold, let remaining) = guide.phase else {
            return XCTFail("RDL should hold in the stretch")
        }
        XCTAssertEqual(remaining, 1, "The prescribed hold should be honoured")
    }

    /// Lateral raises are continuous tension — no reset at all.
    func testContinuousTensionMoveHasNoRepReset() throws {
        let monday = try session(.monday)
        let guide = GuidedSession(session: monday, context: context)
        guide.primeForTesting()

        run(guide) { $0.setLog($0.activeSetLogID)?.exercise?.seedID == "db-lateral-raise" }

        // Watch one full rep of the lateral raise: it must go straight from rep 1 into rep 2.
        var sawReset = false
        var ticks = 0
        while ticks < 400 {
            guide.tickForTesting()
            ticks += 1
            if case .repReset = guide.phase { sawReset = true; break }
            if case .rep(let index, _, _, _, _) = guide.phase, index >= 2 { break }
        }
        XCTAssertFalse(sawReset, "Lateral raise is continuous tension — it must not pause between reps")
    }

    /// Timed work (rope intervals, carries, planks) counts seconds, not reps.
    func testTimedWorkCountsSecondsAndRestsBetweenRounds() throws {
        let saturday = try session(.saturday)
        let guide = GuidedSession(session: saturday, context: context)

        var completions: [(UUID, Int)] = []
        guide.onSetCompleted = { completions.append(($0, $1)) }
        guide.primeForTesting()

        // Rope HIIT opens the day: 30s work.
        run(guide) { if case .timedWork = $0.phase { return true } else { return false } }
        guard case .timedWork(let seconds) = guide.phase else {
            return XCTFail("Rope intervals should be timed work")
        }
        XCTAssertEqual(seconds, 30, "30s work bouts")

        // It must never show a rep counter.
        run(guide) { _ in completions.count == 1 }
        let log = try XCTUnwrap(guide.setLog(completions[0].0))
        XCTAssertEqual(log.exercise?.seedID, "jump-rope-intervals")

        // ...and then rest 15s before the next round — that's the interval protocol.
        run(guide) { if case .gap = $0.phase { return true } else { return false } }
        guard case .gap(let kind, let remaining) = guide.phase else {
            return XCTFail("No rest between rounds")
        }
        XCTAssertEqual(kind, .setRest)
        XCTAssertEqual(remaining, 15, "30s hard / 15s rest")
    }

    /// A side plank is 30s a *side* — timed work has to switch sides too, or you'd only ever
    /// train the left.
    func testTimedUnilateralWorkSwitchesSides() throws {
        let saturday = try session(.saturday)
        let guide = GuidedSession(session: saturday, context: context)
        guide.primeForTesting()

        run(guide, maxTicks: 40_000) { $0.setLog($0.activeSetLogID)?.exercise?.seedID == "side-plank" }
        run(guide) { if case .timedWork = $0.phase { return true } else { return false } }
        XCTAssertEqual(guide.currentSide, .left, "Timed unilateral work must name the side")

        run(guide) { if case .sideSwitch = $0.phase { return true } else { return false } }
        guard case .sideSwitch = guide.phase else { return XCTFail("Side plank never switched sides") }

        run(guide) { if case .timedWork = $0.phase { return true } else { return false } }
        XCTAssertEqual(guide.currentSide, .right, "Second half of a side plank is the other side")
    }

    // MARK: Which half of the rep comes first

    /// The bug you hit on your first workout: a curl starts with your arm STRAIGHT, so the first
    /// move is the lift. The engine opened every rep with the eccentric, which is right for a bench
    /// press and backwards for 20 of the 32 exercises in the library. It was teaching the rep the
    /// wrong way round.
    func testABottomStartMovementLiftsFirst() throws {
        let session = try session(.monday)
        let guide = GuidedSession(session: session, context: context)
        guide.primeForTesting()

        // Skip to the biceps curl (starts at the bottom, arm extended).
        run(guide, maxTicks: 40_000) { $0.setLog($0.activeSetLogID)?.exercise?.seedID == "db-biceps-curl" }
        run(guide) { guide in
            if case .rep = guide.phase { return true } else { return false }
        }

        guard case .rep(_, _, _, let motion, _) = guide.phase else {
            return XCTFail("Expected reps")
        }
        XCTAssertEqual(motion, .up, "A curl must START by curling — not by lowering")
        XCTAssertEqual(guide.word(for: .up), "CURL", "And it should call it what it is")
        XCTAssertEqual(guide.word(for: .down), "LOWER")
    }

    /// A bench press starts locked out, so it lowers first. Both cycles must exist.
    func testATopStartMovementLowersFirst() throws {
        let session = try session(.monday)
        let guide = GuidedSession(session: session, context: context)
        guide.primeForTesting()

        run(guide) { guide in
            if case .rep = guide.phase { return true } else { return false }
        }
        guard case .rep(_, _, _, let motion, _) = guide.phase else {
            return XCTFail("Expected reps")
        }
        XCTAssertEqual(guide.setLog(guide.activeSetLogID)?.exercise?.seedID, "db-bench-press")
        XCTAssertEqual(motion, .down, "A bench press starts at the top — lower first")
        XCTAssertEqual(guide.word(for: .down), "LOWER")
        XCTAssertEqual(guide.word(for: .up), "PRESS", "\"UP\" is a lousy word for a press")
    }

    /// The stretch always gets its turnaround beat — on a bottom-start movement it lands at the END
    /// of the rep, not the middle.
    func testTheStretchPauseIsAtTheEndOfABottomStartRep() throws {
        let session = try session(.monday)
        let guide = GuidedSession(session: session, context: context)
        guide.primeForTesting()

        run(guide, maxTicks: 40_000) { $0.setLog($0.activeSetLogID)?.exercise?.seedID == "db-biceps-curl" }

        var motions: [GuidedSession.Motion] = []
        var ticks = 0
        while ticks < 300 {
            if case .rep(let index, _, _, let motion, _) = guide.phase {
                if motions.last != motion { motions.append(motion) }
                if index >= 2 { break }
            }
            guide.tickForTesting()
            ticks += 1
        }

        // CURL → (squeeze) → LOWER → stretch → next rep.
        XCTAssertEqual(motions.first, .up, "Lift first")
        let downIndex = try XCTUnwrap(motions.firstIndex(of: .down))
        let holdIndex = try XCTUnwrap(motions.firstIndex(of: .bottomHold))
        XCTAssertLessThan(downIndex, holdIndex, "The stretch pause comes AFTER the lowering")
    }

    /// A lat pulldown's concentric goes DOWN. "UP"/"DOWN" as motion names were simply wrong.
    func testThePulldownNamesItsMotionsCorrectly() throws {
        let thursday = try session(.thursday)
        let guide = GuidedSession(session: thursday, context: context)
        guide.primeForTesting()

        run(guide, maxTicks: 40_000) { $0.setLog($0.activeSetLogID)?.exercise?.seedID == "band-lat-pulldown" }
        XCTAssertEqual(guide.word(for: .up), "PULL", "The concentric on a pulldown is a PULL")
        XCTAssertEqual(guide.word(for: .down), "RELEASE")
        XCTAssertNotNil(guide.startCue, "And it should say where to start")
    }

    // MARK: Skipping a set

    /// Life happens mid-set. Skipping must REMOVE the set, not log a zero — a set you didn't do is
    /// not a set you failed, and a 0-rep set would drag every average and chart down as if it were.
    func testSkippingASetRemovesItRatherThanLoggingAZero() throws {
        let session = try session(.monday)
        let guide = GuidedSession(session: session, context: context)

        var completed: [UUID] = []
        var skipped: [UUID] = []
        guide.onSetCompleted = { id, _ in completed.append(id) }
        guide.onSetSkipped = { id in
            skipped.append(id)
            if let log = (session.setLogs ?? []).first(where: { $0.id == id }) {
                WorkoutService.delete(log, context: self.context)
            }
        }
        guide.primeForTesting()

        let skippedID = try XCTUnwrap(guide.activeSetLogID)
        guide.skipCurrentSet()

        XCTAssertEqual(skipped, [skippedID])
        XCTAssertTrue(completed.isEmpty, "A skipped set must never be logged")
        XCTAssertNil(
            (session.setLogs ?? []).first { $0.id == skippedID },
            "The set should be gone, not sitting there as a zero"
        )
        XCTAssertNil(guide.justFinishedSetLogID, "Nothing to show in the log card — you didn't do it")
    }

    /// And the run carries on with the next set rather than stalling.
    func testSkippingASetAdvancesTheRun() throws {
        let session = try session(.monday)
        let guide = GuidedSession(session: session, context: context)
        guide.onSetSkipped = { id in
            if let log = (session.setLogs ?? []).first(where: { $0.id == id }) {
                WorkoutService.delete(log, context: self.context)
            }
        }
        guide.primeForTesting()

        let first = guide.activeSetLogID
        guide.skipCurrentSet()

        // Straight into the next thing — a gap or the paired superset set, never a dead end.
        XCTAssertNotEqual(guide.phase, .finished)
        XCTAssertNotEqual(guide.activeSetLogID, first)
    }

    // MARK: Resume

    /// The bug: relaunching mid-workout (crash, reboot) restarted the guided run at segment zero,
    /// so it either re-ran sets you'd already logged or dropped you somewhere else entirely.
    /// It must pick up at the first set you still owe.
    func testResumingMidWorkoutPicksUpWhereYouLeftOff() throws {
        let session = try session(.monday)

        // Pretend the first two exercises are done — logged before the app died.
        let done = (session.setLogs ?? [])
            .filter { $0.exercise?.seedID == "db-bench-press" || $0.exercise?.seedID == "one-arm-db-row" }
        for set in done {
            set.reps = 8
            WorkoutService.log(set, context: context)
        }

        // A fresh engine over the same session — exactly what happens after a relaunch.
        let guide = GuidedSession(session: session, context: context)
        guide.primeForTesting()

        let resumedAt = guide.setLog(guide.activeSetLogID)?.exercise?.seedID
        XCTAssertNotEqual(resumedAt, "db-bench-press", "Must not re-run a set you already logged")
        XCTAssertNotEqual(resumedAt, "one-arm-db-row", "Must not re-run a set you already logged")
        XCTAssertEqual(resumedAt, "db-incline-press", "Should resume at the first set still owed")

        XCTAssertEqual(
            guide.completedSetCount, done.count,
            "Progress must reflect the sets already in the bank"
        )
    }

    /// Nothing left to do: a relaunch after the last set shouldn't replay the workout.
    func testResumingAFullyLoggedWorkoutFinishesImmediately() throws {
        let session = try session(.monday)
        for set in session.setLogs ?? [] {
            set.reps = 8
            WorkoutService.log(set, context: context)
        }

        let guide = GuidedSession(session: session, context: context)
        guide.primeForTesting()
        XCTAssertTrue(guide.isFinished, "Every set is logged — there's nothing to drive")
    }

    // MARK: Time remaining

    /// The countdown must track the work left, not the wall clock: it has to fall as reps and sets
    /// are actually completed.
    func testRemainingTimeFallsAsWorkIsDone() throws {
        let session = try session(.monday)
        let guide = GuidedSession(session: session, context: context)
        guide.primeForTesting()

        let atStart = guide.remainingSeconds
        XCTAssertGreaterThan(atStart, 0)

        // Grind through a few reps.
        for _ in 0..<20 { guide.tickForTesting() }
        let midSet = guide.remainingSeconds
        XCTAssertLessThan(midSet, atStart, "Reps completed must reduce the time left")

        // ...and through the first whole set.
        run(guide) { guide in
            if case .gap = guide.phase { return true } else { return false }
        }
        XCTAssertLessThan(guide.remainingSeconds, midSet, "A completed set must reduce it further")
    }

    /// The bug that started this: it counted down while paused. Pausing must freeze it dead.
    func testRemainingTimeDoesNotMoveWhilePaused() throws {
        let session = try session(.monday)
        let guide = GuidedSession(session: session, context: context)
        guide.primeForTesting()

        for _ in 0..<5 { guide.tickForTesting() }
        guide.togglePause()

        let frozen = guide.remainingSeconds
        for _ in 0..<30 { guide.tickForTesting() }   // 30 seconds of wall clock
        XCTAssertEqual(guide.remainingSeconds, frozen, "The clock kept draining while paused")

        guide.togglePause()
        for _ in 0..<5 { guide.tickForTesting() }
        XCTAssertLessThan(guide.remainingSeconds, frozen, "And it must resume once unpaused")
    }

    /// It has to land near zero at the end — an estimate that ends 10 minutes out is noise.
    func testRemainingTimeReachesZeroWhenTheWorkoutEnds() throws {
        let session = try session(.monday)
        let guide = GuidedSession(session: session, context: context)
        guide.primeForTesting()

        run(guide, maxTicks: 40_000) { guide in guide.isFinished }
        XCTAssertEqual(guide.remainingSeconds, 0, "Nothing left to do means nothing left on the clock")
    }

    /// The manual logging screen has no engine driving it, so it computes the same thing from the
    /// sets you still owe.
    func testManualRemainingTimeIgnoresTheWallClockAndCountsUnfinishedSets() throws {
        let session = try session(.monday)

        let full = GuidedSession.remainingSeconds(for: session)
        XCTAssertGreaterThan(full, 0)

        // Log every bench set; the remaining time must drop by roughly a bench set's worth each time.
        let bench = (session.setLogs ?? [])
            .filter { $0.exercise?.seedID == "db-bench-press" }
            .sorted { $0.setIndex < $1.setIndex }

        WorkoutService.log(bench[0], context: context)
        let afterOne = GuidedSession.remainingSeconds(for: session)
        XCTAssertLessThan(afterOne, full, "Logging a set must reduce the work left")

        WorkoutService.log(bench[1], context: context)
        XCTAssertLessThan(GuidedSession.remainingSeconds(for: session), afterOne)
    }

    /// The whole workout must run to completion without stalling.
    func testFullWorkoutRunsToCompletion() throws {
        let monday = try session(.monday)
        let guide = GuidedSession(session: monday, context: context)

        var completed = 0
        guide.onSetCompleted = { _, _ in completed += 1 }
        guide.primeForTesting()

        run(guide, maxTicks: 40_000) { guide in guide.isFinished }

        XCTAssertTrue(guide.isFinished)
        XCTAssertEqual(completed, 21, "Every planned set on Monday should have been driven")
    }
}
