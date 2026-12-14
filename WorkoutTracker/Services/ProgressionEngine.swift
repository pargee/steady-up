import Foundation

/// The rules that decide what you lift next. Deterministic, and deliberately free of SwiftData —
/// everything comes in as plain values so every rule can be tested in isolation.
///
/// **Weight is the last lever.** The engine reaches for reps, then consolidation, then time under
/// tension, and only then load. Two gates protect that:
/// - **The tempo gate** — a set where the tempo broke never counts as earned. Rushed reps don't
///   move you up.
/// - **The consolidation rule** — hitting the top of the range once is not enough. You need two
///   consecutive clean sessions at the top before the weight moves.
enum ProgressionEngine {

    // MARK: Inputs

    /// One performed working set, as plain values.
    struct SetPerformance: Equatable {
        var weight: Double
        var loadValue: Double?
        var reps: Int
        var tempoHeld: Bool
        var difficulty: Difficulty

        init(
            weight: Double = 0,
            loadValue: Double? = nil,
            reps: Int = 0,
            tempoHeld: Bool = true,
            difficulty: Difficulty = .moderate
        ) {
            self.weight = weight
            self.loadValue = loadValue
            self.reps = reps
            self.tempoHeld = tempoHeld
            self.difficulty = difficulty
        }
    }

    /// What one session's working sets amounted to for a single exercise.
    ///
    /// The reps that count are the **fewest** across the working sets, not the best set: double
    /// progression means you've earned the top of the range only when *every* set got there.
    ///
    /// Difficulty is read off the **first** working set, and that distinction is load-bearing.
    /// By the program's own anchors, `hard` = 0–1 reps in reserve — which is exactly what the last
    /// set at the top of the range *should* feel like. Treating "any hard set" as a hard session
    /// would mean a correctly-earned third set both blocked consolidation and tripped the fatigue
    /// brake: you'd grind forever while the app kept shaving reps off you for training hard.
    ///
    /// The first set is the honest signal. If you're already at 0–1 in reserve while *fresh*, the
    /// weight is genuinely too heavy. A hard final set is just fatigue, which is the point.
    struct SessionSummary: Equatable {
        var date: Date
        var weight: Double
        var loadValue: Double?
        var reps: Int
        var tempoHeld: Bool
        /// Difficulty of the first working set — "is this load right?", not "did I work hard?".
        var difficulty: Difficulty
        /// Hardest set of the session. Kept for display; deliberately NOT used to gate progression.
        var hardestDifficulty: Difficulty

        /// Nil when the session had no working sets (all warmup / calibration / finisher).
        init?(date: Date, workingSets: [SetPerformance]) {
            guard let first = workingSets.first else { return nil }
            self.date = date
            self.weight = workingSets.map(\.weight).max() ?? 0
            self.loadValue = workingSets.compactMap(\.loadValue).max()
            self.reps = workingSets.map(\.reps).min() ?? 0
            self.tempoHeld = workingSets.allSatisfy(\.tempoHeld)
            self.difficulty = first.difficulty
            self.hardestDifficulty = workingSets.contains { $0.difficulty == .hard } ? .hard
                : workingSets.contains { $0.difficulty == .moderate } ? .moderate
                : .easy
        }
    }

    /// The exercise's progression parameters.
    struct Plan: Equatable {
        var repLow: Int
        var repHigh: Int
        var loadType: LoadType
        var isTimed: Bool

        init(repLow: Int = 8, repHigh: Int = 12, loadType: LoadType = .dumbbell, isTimed: Bool = false) {
            self.repLow = repLow
            self.repHigh = repHigh
            self.loadType = loadType
            self.isTimed = isTimed
        }
    }

    // MARK: Outputs

    enum Action: String, Equatable {
        /// First time on this exercise — find a working weight.
        case calibrate
        /// Add a rep at the same load.
        case addReps
        /// Repeat what you did. Something said "don't move up yet".
        case holdReps
        /// At the top of the range, clean, once. Do it again to earn the weight.
        case consolidate
        /// Earned it — the load goes up and reps reset to the bottom.
        case addLoad
        /// The weight is too heavy: form broke AND it was a grind. Take load off.
        case reduceLoad
        /// Nothing left to load (bodyweight) — buy stimulus with time under tension instead.
        case addTime
        /// Timed work: progression isn't rep-based.
        case maintain
    }

    struct Recommendation: Equatable {
        var action: Action
        var targetWeight: Double
        var targetLoadValue: Double?
        var targetReps: Int
        /// Seconds to add to the eccentric — the time-under-tension lever.
        var eccentricDelta: Int = 0
        /// Short, shown as a badge: "Add 5 lb".
        var headline: String
        /// The reasoning, in a sentence.
        var note: String
    }

    /// Cached bookkeeping. Recomputed from history rather than incremented, so it can't drift.
    struct State: Equatable {
        var topRangeCleanStreak: Int = 0
        var consecutiveHardSessions: Int = 0
    }

    // MARK: Rules

    /// A session counts as *clean at the top* when every working set reached the top of the range,
    /// held tempo, and cost no more than moderate effort.
    static func isCleanAtTop(_ session: SessionSummary, plan: Plan) -> Bool {
        session.reps >= plan.repHigh
            && session.tempoHeld
            && session.difficulty != .hard
    }

    /// `sessions` newest-first.
    static func state(from sessions: [SessionSummary], plan: Plan) -> State {
        var state = State()

        for session in sessions {
            guard session.difficulty == .hard else { break }
            state.consecutiveHardSessions += 1
        }

        // The streak only counts sessions at the *same* load — adding weight resets it, which is
        // exactly what should happen.
        var streakWeight: Double?
        for session in sessions {
            guard isCleanAtTop(session, plan: plan) else { break }
            if let weight = streakWeight, weight != session.weight { break }
            streakWeight = session.weight
            state.topRangeCleanStreak += 1
        }

        return state
    }

    /// The recommendation for the next session. `sessions` newest-first.
    static func recommend(sessions: [SessionSummary], plan: Plan) -> Recommendation {
        if plan.isTimed {
            return Recommendation(
                action: .maintain,
                targetWeight: sessions.first?.weight ?? 0,
                targetLoadValue: sessions.first?.loadValue,
                targetReps: 0,
                headline: "Timed",
                note: "Progress by adding rounds or trimming rest — not reps."
            )
        }

        // No history: calibrate. Deliberately conservative — start at the bottom of the range with
        // reps in reserve, so the first working weight is one you can actually own.
        guard let last = sessions.first else {
            return Recommendation(
                action: .calibrate,
                targetWeight: 0,
                targetLoadValue: plan.loadType == .band ? 1 : nil,
                targetReps: plan.repLow,
                headline: "Calibrate",
                note: "First time. Find a weight you can do \(plan.repLow) reps with, keeping 2+ reps in reserve."
            )
        }

        let state = state(from: sessions, plan: plan)
        let load = LoadDescription(plan.loadType, weight: last.weight, level: last.loadValue)

        // The fatigue brake comes before everything: rated hard twice running means back off,
        // regardless of what the reps say.
        if state.consecutiveHardSessions >= 2 {
            return Recommendation(
                action: .holdReps,
                targetWeight: last.weight,
                targetLoadValue: last.loadValue,
                targetReps: max(plan.repLow, last.reps - 1),
                headline: "Back off",
                note: "Hard two sessions running. Shave a rep and rebuild — form first."
            )
        }

        // Form broke AND it was a grind. Those two together aren't a coaching cue, they're a verdict:
        // the weight is too heavy. Telling you to "repeat it clean" at a load you can't control is
        // how people get hurt — take the load off instead.
        if !last.tempoHeld, last.difficulty == .hard {
            return reduceLoad(last: last, plan: plan)
        }

        // The tempo gate: rushed reps don't count. Repeat the session cleanly before moving.
        guard last.tempoHeld else {
            return Recommendation(
                action: .holdReps,
                targetWeight: last.weight,
                targetLoadValue: last.loadValue,
                targetReps: last.reps,
                headline: "Repeat it clean",
                note: "Tempo broke last time, so it doesn't count. Same weight, same reps — hold the tempo."
            )
        }

        // A single hard session below the top: hold, don't push.
        if last.difficulty == .hard {
            return Recommendation(
                action: .holdReps,
                targetWeight: last.weight,
                targetLoadValue: last.loadValue,
                targetReps: last.reps,
                headline: "Hold",
                note: "That was hard. Repeat it before adding anything."
            )
        }

        // At the top of the range, clean.
        if isCleanAtTop(last, plan: plan) {
            if state.topRangeCleanStreak >= 2 {
                return earnedLoad(last: last, plan: plan, load: load)
            }
            return Recommendation(
                action: .consolidate,
                targetWeight: last.weight,
                targetLoadValue: last.loadValue,
                targetReps: plan.repHigh,
                headline: "Consolidate",
                note: "First clean session at \(plan.repHigh) reps. Hold it clean once more and \(load.increaseVerb)."
            )
        }

        // The default lever: one more rep.
        return Recommendation(
            action: .addReps,
            targetWeight: last.weight,
            targetLoadValue: last.loadValue,
            targetReps: min(last.reps + 1, plan.repHigh),
            headline: "+1 rep",
            note: "Aim for \(min(last.reps + 1, plan.repHigh)) reps at \(load.description)."
        )
    }

    /// Form broke under load. Back the weight off — one increment for dumbbells, a band level, and
    /// for bodyweight there's nothing to remove so we cut the tempo instead.
    private static func reduceLoad(last: SessionSummary, plan: Plan) -> Recommendation {
        switch plan.loadType {
        case .bodyweight:
            return Recommendation(
                action: .reduceLoad,
                targetWeight: last.weight,
                targetLoadValue: last.loadValue,
                targetReps: max(plan.repLow, last.reps - 2),
                eccentricDelta: -1,
                headline: "Too heavy",
                note: "Form broke and it was a grind. No load to drop, so speed the eccentric back up by 1s and take 2 reps off until it's clean."
            )

        case .band:
            let lighter = max((last.loadValue ?? 2) - 1, 1)
            return Recommendation(
                action: .reduceLoad,
                targetWeight: last.weight,
                targetLoadValue: lighter,
                targetReps: plan.repLow,
                headline: "Drop a level",
                note: "Form broke AND it was a grind — that means the band's too heavy, not that you need to try harder. Back to level \(Int(lighter)) and earn it clean."
            )

        case .dumbbell, .vestBodyweight:
            let increment = plan.loadType.increment
            let lighter = max(last.weight - increment, 0)
            return Recommendation(
                action: .reduceLoad,
                targetWeight: lighter,
                targetLoadValue: last.loadValue,
                targetReps: plan.repLow,
                headline: "-\(increment.clean) \(plan.loadType.loadUnit)",
                note: "Form broke AND it was a grind — the weight is too heavy, not you. Drop to \(lighter.clean) \(plan.loadType.loadUnit) and own it before going back up."
            )
        }
    }

    /// Two clean sessions at the top — the weight has been earned. Bodyweight has no load to add,
    /// so it buys stimulus with a slower eccentric instead.
    private static func earnedLoad(last: SessionSummary, plan: Plan, load: LoadDescription) -> Recommendation {
        switch plan.loadType {
        case .bodyweight:
            return Recommendation(
                action: .addTime,
                targetWeight: last.weight,
                targetLoadValue: last.loadValue,
                targetReps: plan.repLow,
                eccentricDelta: 1,
                headline: "Slow it down",
                note: "Two clean sessions at the top, and no load to add — slow the eccentric by 1s and rebuild from \(plan.repLow) reps."
            )

        case .band:
            let next = (last.loadValue ?? 1) + 1
            return Recommendation(
                action: .addLoad,
                targetWeight: last.weight,
                targetLoadValue: next,
                targetReps: plan.repLow,
                headline: "Level \(Int(next))",
                note: "Two clean sessions at the top. Step up to band level \(Int(next)) and drop back to \(plan.repLow) reps."
            )

        case .dumbbell, .vestBodyweight:
            let increment = plan.loadType.increment
            let next = last.weight + increment
            return Recommendation(
                action: .addLoad,
                targetWeight: next,
                targetLoadValue: last.loadValue,
                targetReps: plan.repLow,
                headline: "+\(increment.clean) \(plan.loadType.loadUnit)",
                note: "Two clean sessions at \(plan.repHigh) reps. Earned it — go to \(next.clean) \(plan.loadType.loadUnit) and drop back to \(plan.repLow) reps."
            )
        }
    }

    // MARK: Autoregulated deload

    /// One lift stalling is noise. Several at once is a systemic signal — you're under-recovered,
    /// not weak. PROJECT-PLAN §4 deliberately has no calendar deload: the app watches for the
    /// pattern and *suggests* a light week instead of forcing one on a schedule.
    struct DeloadSuggestion: Equatable {
        var stalledExercises: [String]
        var note: String
    }

    /// A lift counts as stalled when the engine is telling it to back off or hold — hard twice
    /// running, or reps that won't move. Consolidating doesn't count: that's progress.
    static func isStalled(_ recommendation: Recommendation) -> Bool {
        recommendation.action == .holdReps || recommendation.action == .reduceLoad
    }

    /// `threshold` is how many lifts must be stalled at once before it's worth saying anything.
    static func deloadSuggestion(
        stalled: [String],
        threshold: Int = 3
    ) -> DeloadSuggestion? {
        guard stalled.count >= threshold else { return nil }
        return DeloadSuggestion(
            stalledExercises: stalled,
            note: "\(stalled.count) lifts have stalled at once — that's usually recovery, not strength. Take a light week: same movements, half the sets, leave 3+ reps in reserve."
        )
    }

    /// Phrasing helper so the notes read like a coach rather than a database.
    private struct LoadDescription {
        let description: String
        let increaseVerb: String

        init(_ loadType: LoadType, weight: Double, level: Double?) {
            switch loadType {
            case .band:
                description = "band level \(Int(level ?? 1))"
                increaseVerb = "we step up a band level"
            case .bodyweight:
                description = "bodyweight"
                increaseVerb = "we slow the eccentric"
            case .dumbbell, .vestBodyweight:
                description = "\(weight.clean) \(loadType.loadUnit)"
                increaseVerb = "we add \(loadType.increment.clean) \(loadType.loadUnit)"
            }
        }
    }
}
