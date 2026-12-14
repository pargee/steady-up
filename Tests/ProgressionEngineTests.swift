import XCTest
@testable import WorkoutTracker

/// One test per progression rule. The engine is pure, so these need no store and no UI.
final class ProgressionEngineTests: XCTestCase {

    private let bench = ProgressionEngine.Plan(repLow: 8, repHigh: 12, loadType: .dumbbell)
    private let lateral = ProgressionEngine.Plan(repLow: 12, repHigh: 20, loadType: .dumbbell)

    /// Sessions are newest-first; this builds them oldest-first for readability.
    private func history(_ sessions: [ProgressionEngine.SessionSummary?]) -> [ProgressionEngine.SessionSummary] {
        sessions.compactMap { $0 }.reversed()
    }

    private func session(
        _ daysAgo: Int,
        weight: Double,
        reps: Int,
        tempoHeld: Bool = true,
        difficulty: Difficulty = .moderate,
        sets: Int = 3
    ) -> ProgressionEngine.SessionSummary? {
        ProgressionEngine.SessionSummary(
            date: Date(timeIntervalSince1970: 1_000_000 + Double(100 - daysAgo) * 86_400),
            workingSets: (0..<sets).map { _ in
                ProgressionEngine.SetPerformance(
                    weight: weight, reps: reps, tempoHeld: tempoHeld, difficulty: difficulty
                )
            }
        )
    }

    // MARK: Calibration

    func testFirstTimeCalibrates() {
        let rec = ProgressionEngine.recommend(sessions: [], plan: bench)
        XCTAssertEqual(rec.action, .calibrate)
        XCTAssertEqual(rec.targetReps, 8, "Calibration starts at the BOTTOM of the range")
        XCTAssertTrue(rec.note.contains("2+ reps in reserve"), "Must tell you to leave reps in reserve")
    }

    // MARK: The rep lever

    func testBelowTopOfRangeAddsOneRep() {
        let rec = ProgressionEngine.recommend(
            sessions: history([session(1, weight: 30, reps: 9)]),
            plan: bench
        )
        XCTAssertEqual(rec.action, .addReps)
        XCTAssertEqual(rec.targetWeight, 30, "The weight must not move yet")
        XCTAssertEqual(rec.targetReps, 10)
    }

    // MARK: Consolidation — the rule that stops you adding weight too early

    func testFirstCleanSessionAtTopConsolidatesRatherThanAddingWeight() {
        let rec = ProgressionEngine.recommend(
            sessions: history([session(1, weight: 30, reps: 12)]),
            plan: bench
        )
        XCTAssertEqual(rec.action, .consolidate, "Hitting the top ONCE must not add weight")
        XCTAssertEqual(rec.targetWeight, 30)
        XCTAssertEqual(rec.targetReps, 12, "Repeat the top of the range")
    }

    func testTwoCleanSessionsAtTopEarnsTheWeight() {
        let rec = ProgressionEngine.recommend(
            sessions: history([
                session(2, weight: 30, reps: 12),
                session(1, weight: 30, reps: 12),
            ]),
            plan: bench
        )
        XCTAssertEqual(rec.action, .addLoad)
        XCTAssertEqual(rec.targetWeight, 35, "+5 lb")
        XCTAssertEqual(rec.targetReps, 8, "Reps reset to the bottom of the range")
        XCTAssertEqual(rec.headline, "+5 lb")
    }

    /// The streak is per-load. Adding weight must reset it, or you'd "inherit" a streak and
    /// double-jump the load.
    func testStreakResetsWhenTheWeightChanges() {
        let sessions = history([
            session(3, weight: 30, reps: 12),
            session(2, weight: 30, reps: 12),
            session(1, weight: 35, reps: 12),   // first session at the new weight
        ])
        let state = ProgressionEngine.state(from: sessions, plan: bench)
        XCTAssertEqual(state.topRangeCleanStreak, 1, "The streak at 35 lb starts over")

        let rec = ProgressionEngine.recommend(sessions: sessions, plan: bench)
        XCTAssertEqual(rec.action, .consolidate, "Must earn 35 lb again before going to 40")
    }

    // MARK: The tempo gate

    func testTempoBreakDoesNotCountTowardTheWeightIncrease() {
        let rec = ProgressionEngine.recommend(
            sessions: history([
                session(2, weight: 30, reps: 12),
                session(1, weight: 30, reps: 12, tempoHeld: false),   // rushed
            ]),
            plan: bench
        )
        XCTAssertEqual(rec.action, .holdReps, "Rushed reps must not earn the weight")
        XCTAssertEqual(rec.targetWeight, 30)
        XCTAssertTrue(rec.note.lowercased().contains("tempo"), "Say why")
    }

    func testTempoBreakBreaksTheCleanStreak() {
        let sessions = history([
            session(3, weight: 30, reps: 12),
            session(2, weight: 30, reps: 12, tempoHeld: false),
            session(1, weight: 30, reps: 12),
        ])
        let state = ProgressionEngine.state(from: sessions, plan: bench)
        XCTAssertEqual(state.topRangeCleanStreak, 1, "The dirty session breaks the run")
    }

    // MARK: The fatigue brake

    func testHardTwoSessionsRunningBacksOff() {
        let rec = ProgressionEngine.recommend(
            sessions: history([
                session(2, weight: 30, reps: 10, difficulty: .hard),
                session(1, weight: 30, reps: 10, difficulty: .hard),
            ]),
            plan: bench
        )
        XCTAssertEqual(rec.action, .holdReps)
        XCTAssertEqual(rec.targetReps, 9, "Shave a rep")
        XCTAssertEqual(rec.targetWeight, 30, "Never add load into accumulated fatigue")
    }

    /// A hard session at the top of the range must NOT earn the weight, even twice running —
    /// the brake outranks the consolidation.
    func testHardSessionsAtTheTopDoNotEarnTheWeight() {
        let rec = ProgressionEngine.recommend(
            sessions: history([
                session(2, weight: 30, reps: 12, difficulty: .hard),
                session(1, weight: 30, reps: 12, difficulty: .hard),
            ]),
            plan: bench
        )
        XCTAssertNotEqual(rec.action, .addLoad, "Grinding at the top is not earning it")
        XCTAssertEqual(rec.action, .holdReps)
    }

    func testOneHardSessionHoldsRatherThanAddingARep() {
        let rec = ProgressionEngine.recommend(
            sessions: history([session(1, weight: 30, reps: 9, difficulty: .hard)]),
            plan: bench
        )
        XCTAssertEqual(rec.action, .holdReps)
        XCTAssertEqual(rec.targetReps, 9, "Repeat it, don't push")
    }

    // MARK: Set-level strictness

    /// Double progression means EVERY working set reached the top — not just your best one.
    func testTopOfRangeRequiresAllSetsNotJustTheBest() {
        let mixed = ProgressionEngine.SessionSummary(
            date: Date(timeIntervalSince1970: 1_000_000),
            workingSets: [
                .init(weight: 30, reps: 12),
                .init(weight: 30, reps: 12),
                .init(weight: 30, reps: 9),   // the last set fell short
            ]
        )
        let rec = ProgressionEngine.recommend(sessions: [mixed!], plan: bench)
        XCTAssertEqual(rec.action, .addReps, "One short set means the range isn't earned")
        XCTAssertEqual(rec.targetReps, 10, "Build from the WEAKEST set, not the best")
    }

    /// The stall this was written to prevent.
    ///
    /// `hard` means 0–1 reps in reserve, which is exactly what the LAST set at the top of the range
    /// should feel like. If a hard final set marked the whole session hard, you could never
    /// consolidate — and two such sessions would trip the fatigue brake and shave a rep off you.
    /// You'd grind forever while the app punished you for training hard.
    func testAHardFinalSetDoesNotBlockProgressOrTripTheBrake() {
        func session(_ day: Int) -> ProgressionEngine.SessionSummary {
            ProgressionEngine.SessionSummary(
                date: Date(timeIntervalSince1970: Double(day) * 86_400),
                workingSets: [
                    .init(weight: 30, reps: 12, difficulty: .moderate),  // fresh: the load is right
                    .init(weight: 30, reps: 12, difficulty: .moderate),
                    .init(weight: 30, reps: 12, difficulty: .hard),      // fatigued: normal, earned
                ]
            )!
        }

        let sessions = [session(2), session(1)]   // newest first

        let state = ProgressionEngine.state(from: sessions, plan: bench)
        XCTAssertEqual(state.topRangeCleanStreak, 2, "A hard last set must still count as clean at the top")
        XCTAssertEqual(state.consecutiveHardSessions, 0, "A hard last set is not an overreached session")

        let rec = ProgressionEngine.recommend(sessions: sessions, plan: bench)
        XCTAssertEqual(rec.action, .addLoad, "Two clean sessions at the top — the weight is earned")
        XCTAssertEqual(rec.targetWeight, 35)
    }

    /// The flip side: hard on the FIRST set means the load really is too heavy — you're at 0–1 in
    /// reserve while fresh. That must still trip the brake.
    func testHardOnTheFirstSetIsARealSignal() {
        func session(_ day: Int) -> ProgressionEngine.SessionSummary {
            ProgressionEngine.SessionSummary(
                date: Date(timeIntervalSince1970: Double(day) * 86_400),
                workingSets: [
                    .init(weight: 30, reps: 10, difficulty: .hard),   // grinding while fresh
                    .init(weight: 30, reps: 9, difficulty: .hard),
                ]
            )!
        }

        let sessions = [session(2), session(1)]
        let state = ProgressionEngine.state(from: sessions, plan: bench)
        XCTAssertEqual(state.consecutiveHardSessions, 2)

        let rec = ProgressionEngine.recommend(sessions: sessions, plan: bench)
        XCTAssertEqual(rec.action, .holdReps, "Back off when the weight is too heavy from rep one")
    }

    /// You hit this on your first workout: tempo broke AND you rated it too hard. Those two
    /// together are not a coaching cue, they're a verdict — the weight is too heavy. Telling you to
    /// "repeat it clean" at a load you can't control is how people get hurt.
    func testFormBreakingUnderAGrindDropsTheWeight() {
        let rec = ProgressionEngine.recommend(
            sessions: history([
                session(1, weight: 35, reps: 8, tempoHeld: false, difficulty: .hard),
            ]),
            plan: bench
        )
        XCTAssertEqual(rec.action, .reduceLoad, "Form broke under load — take the load off")
        XCTAssertEqual(rec.targetWeight, 30, "Down one increment")
        XCTAssertEqual(rec.targetReps, 8, "And rebuild from the bottom of the range")
        XCTAssertTrue(rec.note.contains("too heavy"), "Say why, plainly")
    }

    /// Tempo broke but it felt fine? That's a discipline problem, not a load problem — repeat it,
    /// don't drop the weight. The two failures are distinguishable and must be treated differently.
    func testRushedButEasyRepeatsRatherThanDroppingWeight() {
        let rec = ProgressionEngine.recommend(
            sessions: history([
                session(1, weight: 30, reps: 10, tempoHeld: false, difficulty: .easy),
            ]),
            plan: bench
        )
        XCTAssertEqual(rec.action, .holdReps, "Rushing an easy set means slow down, not go lighter")
        XCTAssertEqual(rec.targetWeight, 30)
    }

    /// A dropped weight counts as a stall, so several at once still surface the deload.
    func testReducingLoadCountsAsAStall() {
        let rec = ProgressionEngine.recommend(
            sessions: history([
                session(1, weight: 35, reps: 8, tempoHeld: false, difficulty: .hard),
            ]),
            plan: bench
        )
        XCTAssertTrue(ProgressionEngine.isStalled(rec))
    }

    /// One rushed set taints the session — you can't average your way past the tempo gate.
    func testASingleRushedSetBreaksTheSession() {
        let mixed = ProgressionEngine.SessionSummary(
            date: Date(timeIntervalSince1970: 1_000_000),
            workingSets: [
                .init(weight: 30, reps: 12, tempoHeld: true),
                .init(weight: 30, reps: 12, tempoHeld: false),
            ]
        )
        XCTAssertFalse(mixed!.tempoHeld)
        XCTAssertFalse(ProgressionEngine.isCleanAtTop(mixed!, plan: bench))
    }

    // MARK: Load types

    /// The small-increment fix: isolation lifts get wide ranges, so 5 lb is a small relative step
    /// by the time you take it.
    func testIsolationRidesTheWideRangeBeforeAddingFivePounds() {
        let rec = ProgressionEngine.recommend(
            sessions: history([session(1, weight: 10, reps: 15)]),
            plan: lateral
        )
        XCTAssertEqual(rec.action, .addReps)
        XCTAssertEqual(rec.targetReps, 16, "Keep buying reps — 10 -> 15 lb is a 50% jump")
        XCTAssertEqual(rec.targetWeight, 10)
    }

    func testBandSteppsUpALevelRatherThanAddingPounds() {
        let plan = ProgressionEngine.Plan(repLow: 12, repHigh: 20, loadType: .band)
        let sessions = history([
            ProgressionEngine.SessionSummary(date: Date(timeIntervalSince1970: 1), workingSets: [
                .init(weight: 0, loadValue: 2, reps: 20),
            ]),
            ProgressionEngine.SessionSummary(date: Date(timeIntervalSince1970: 2), workingSets: [
                .init(weight: 0, loadValue: 2, reps: 20),
            ]),
        ])
        let rec = ProgressionEngine.recommend(sessions: sessions, plan: plan)
        XCTAssertEqual(rec.action, .addLoad)
        XCTAssertEqual(rec.targetLoadValue, 3, "Bands step a level, they don't take pounds")
        XCTAssertEqual(rec.targetReps, 12)
    }

    /// Bodyweight has no load to add, so the engine reaches for time under tension instead.
    func testBodyweightSlowsTheEccentricInsteadOfAddingLoad() {
        let plan = ProgressionEngine.Plan(repLow: 10, repHigh: 15, loadType: .bodyweight)
        let rec = ProgressionEngine.recommend(
            sessions: history([
                session(2, weight: 0, reps: 15),
                session(1, weight: 0, reps: 15),
            ]),
            plan: plan
        )
        XCTAssertEqual(rec.action, .addTime)
        XCTAssertEqual(rec.eccentricDelta, 1, "Slow the eccentric by 1s")
        XCTAssertEqual(rec.targetReps, 10, "And rebuild from the bottom of the range")
    }

    func testTimedWorkIsNotRepProgressed() {
        let plan = ProgressionEngine.Plan(loadType: .bodyweight, isTimed: true)
        let rec = ProgressionEngine.recommend(sessions: [], plan: plan)
        XCTAssertEqual(rec.action, .maintain)
    }

    // MARK: Autoregulated deload

    /// One lift stalling is noise — the app must not cry wolf.
    func testOneOrTwoStalledLiftsIsNotADeload() {
        XCTAssertNil(ProgressionEngine.deloadSuggestion(stalled: ["Bench"]))
        XCTAssertNil(ProgressionEngine.deloadSuggestion(stalled: ["Bench", "Row"]))
    }

    /// Several at once is a systemic signal: you're under-recovered, not weak.
    func testThreeStalledLiftsSuggestsALightWeek() throws {
        let suggestion = try XCTUnwrap(
            ProgressionEngine.deloadSuggestion(stalled: ["Bench", "Row", "Squat"])
        )
        XCTAssertEqual(suggestion.stalledExercises.count, 3)
        XCTAssertTrue(suggestion.note.lowercased().contains("light week"), "Say what to do about it")
        XCTAssertTrue(suggestion.note.lowercased().contains("recovery"), "And why")
    }

    /// Consolidating is progress, not a stall — it must never feed the deload signal.
    func testConsolidatingDoesNotCountAsStalled() {
        let consolidating = ProgressionEngine.recommend(
            sessions: history([session(1, weight: 30, reps: 12)]),
            plan: bench
        )
        XCTAssertEqual(consolidating.action, .consolidate)
        XCTAssertFalse(ProgressionEngine.isStalled(consolidating), "Consolidation is progress")

        let climbing = ProgressionEngine.recommend(
            sessions: history([session(1, weight: 30, reps: 9)]),
            plan: bench
        )
        XCTAssertFalse(ProgressionEngine.isStalled(climbing), "Adding a rep is progress")

        let braked = ProgressionEngine.recommend(
            sessions: history([
                session(2, weight: 30, reps: 10, difficulty: .hard),
                session(1, weight: 30, reps: 10, difficulty: .hard),
            ]),
            plan: bench
        )
        XCTAssertTrue(ProgressionEngine.isStalled(braked), "Backing off IS a stall")
    }

    // MARK: The whole arc

    /// The flow, end to end: calibrate → climb the reps → consolidate → earn the weight → reset.
    func testTheFullDoubleProgressionArc() {
        var sessions: [ProgressionEngine.SessionSummary] = []

        // Week 1, first ever.
        var rec = ProgressionEngine.recommend(sessions: sessions, plan: bench)
        XCTAssertEqual(rec.action, .calibrate)

        // Calibrated at 30 lb × 8. Now climb: 8 → 9 → 10 → 11 → 12.
        for reps in 8...11 {
            sessions.insert(session(0, weight: 30, reps: reps)!, at: 0)
            rec = ProgressionEngine.recommend(sessions: sessions, plan: bench)
            XCTAssertEqual(rec.action, .addReps, "At \(reps) reps we should still be adding reps")
            XCTAssertEqual(rec.targetReps, reps + 1)
            XCTAssertEqual(rec.targetWeight, 30, "The weight must not move mid-climb")
        }

        // First session at the top.
        sessions.insert(session(0, weight: 30, reps: 12)!, at: 0)
        rec = ProgressionEngine.recommend(sessions: sessions, plan: bench)
        XCTAssertEqual(rec.action, .consolidate, "Top of the range once is not enough")

        // Second clean session at the top — earned.
        sessions.insert(session(0, weight: 30, reps: 12)!, at: 0)
        rec = ProgressionEngine.recommend(sessions: sessions, plan: bench)
        XCTAssertEqual(rec.action, .addLoad)
        XCTAssertEqual(rec.targetWeight, 35)
        XCTAssertEqual(rec.targetReps, 8, "Back to the bottom of the range at the new weight")
    }
}
