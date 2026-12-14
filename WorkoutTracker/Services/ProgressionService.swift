import Foundation
import SwiftData

/// Bridges the store to the pure `ProgressionEngine`: pulls history, hands the engine plain values,
/// and caches the result on `ProgressionState`.
@MainActor
enum ProgressionService {

    /// How far back to look. Enough to see a streak; not so far that a months-old block skews it.
    private static let sessionWindow = 8

    // MARK: Reading

    static func recommendation(
        for exercise: Exercise,
        plannedRepLow: Int? = nil,
        plannedRepHigh: Int? = nil,
        excluding session: WorkoutSession? = nil,
        context: ModelContext
    ) -> ProgressionEngine.Recommendation {
        let plan = ProgressionEngine.Plan(
            repLow: plannedRepLow ?? exercise.defaultRepRangeLow,
            repHigh: plannedRepHigh ?? exercise.defaultRepRangeHigh,
            loadType: exercise.loadType,
            isTimed: exercise.isTimed
        )
        let history = self.history(for: exercise, excluding: session, context: context)
        return ProgressionEngine.recommend(sessions: history, plan: plan)
    }

    /// Session summaries for an exercise, newest first.
    ///
    /// Warmups, calibration sets and finishers are excluded — none of them represent a working
    /// weight, and letting them in would let a 20/20 finisher drag your bench recommendation down.
    static func history(
        for exercise: Exercise,
        excluding session: WorkoutSession? = nil,
        context: ModelContext
    ) -> [ProgressionEngine.SessionSummary] {
        let exerciseID = exercise.id
        let excludedID = session?.id

        var descriptor = FetchDescriptor<SetLog>(
            predicate: #Predicate { log in
                log.exercise?.id == exerciseID
                    && log.completedAt != nil
                    && !log.isWarmup
                    && !log.isCalibration
                    && !log.isAccessory
            },
            sortBy: [SortDescriptor(\.completedAt, order: .reverse)]
        )
        descriptor.fetchLimit = sessionWindow * 8   // generous: several sets per session

        let logs = (try? context.fetch(descriptor)) ?? []

        // Group by the session they belong to.
        //
        // The sets are sorted *within* each session by setIndex, and that is load-bearing: the fetch
        // above is newest-first, so appending in fetch order would hand the engine each session's
        // sets backwards. The engine judges a session by its FIRST working set (a hard last set is
        // just fatigue, not a stall) — feed it the last set as the first and every honest 3rd-set
        // grind reads as "the load is too heavy" and progression jams.
        var bySession: [UUID: (date: Date, sets: [(index: Int, performance: ProgressionEngine.SetPerformance)])] = [:]
        var order: [UUID] = []

        for log in logs {
            guard let parent = log.session, parent.id != excludedID, parent.isComplete else { continue }
            let performance = ProgressionEngine.SetPerformance(
                weight: log.weight,
                loadValue: log.loadValue,
                reps: log.reps,
                tempoHeld: log.tempoHeld,
                difficulty: log.difficulty
            )
            if bySession[parent.id] == nil {
                bySession[parent.id] = (parent.date, [])
                order.append(parent.id)
            }
            bySession[parent.id]?.sets.append((log.setIndex, performance))
        }

        return order
            .compactMap { id -> ProgressionEngine.SessionSummary? in
                guard let entry = bySession[id] else { return nil }
                let ordered = entry.sets
                    .sorted { $0.index < $1.index }
                    .map(\.performance)
                return ProgressionEngine.SessionSummary(date: entry.date, workingSets: ordered)
            }
            .sorted { $0.date > $1.date }
            .prefix(sessionWindow)
            .map { $0 }
    }

    // MARK: Writing

    /// Recomputes the cached `ProgressionState` for every exercise in a finished session.
    ///
    /// Recomputed from history rather than incremented — an incremented counter drifts the first
    /// time a set is edited or a session is deleted.
    static func refreshStates(after session: WorkoutSession, context: ModelContext) {
        refreshStates(for: session.exercisesPerformed, context: context)
    }

    /// Recomputes state for specific exercises. Editing history needs this: deleting the last set of
    /// an exercise removes it from `exercisesPerformed`, so the caller has to name the exercises it
    /// touched — otherwise the state cached from the set you just deleted would live on forever.
    static func refreshStates(for exercises: [Exercise], context: ModelContext) {
        for exercise in exercises {
            let plan = ProgressionEngine.Plan(
                repLow: exercise.defaultRepRangeLow,
                repHigh: exercise.defaultRepRangeHigh,
                loadType: exercise.loadType,
                isTimed: exercise.isTimed
            )
            let history = history(for: exercise, context: context)
            let computed = ProgressionEngine.state(from: history, plan: plan)
            let recommendation = ProgressionEngine.recommend(sessions: history, plan: plan)

            let state = existingState(for: exercise, context: context)
                ?? {
                    let new = ProgressionState(exercise: exercise)
                    context.insert(new)
                    return new
                }()

            state.exercise = exercise
            state.topRangeCleanStreak = computed.topRangeCleanStreak
            state.consecutiveHardSessions = computed.consecutiveHardSessions
            state.currentTargetWeight = recommendation.targetWeight
            state.currentRepRangeLow = plan.repLow
            state.currentRepRangeHigh = plan.repHigh
            state.lastRecommendationNote = recommendation.note
            state.updatedAt = Date()
        }

        try? context.save()
    }

    private static func existingState(for exercise: Exercise, context: ModelContext) -> ProgressionState? {
        let exerciseID = exercise.id
        let descriptor = FetchDescriptor<ProgressionState>(
            predicate: #Predicate { $0.exercise?.id == exerciseID }
        )
        return (try? context.fetch(descriptor))?.first
    }

    /// Watches for several lifts stalling at once. Only considers exercises you've actually trained
    /// recently — a lift you abandoned two months ago isn't "stalled", it's just old.
    static func deloadSuggestion(context: ModelContext, withinDays: Int = 14) -> ProgressionEngine.DeloadSuggestion? {
        let cutoff = Calendar.current.date(byAdding: .day, value: -withinDays, to: Date()) ?? .distantPast

        var recent: [Exercise] = []
        var seen: Set<UUID> = []
        for session in ProgressStats.completedSessions(context: context) where session.date >= cutoff {
            for exercise in session.exercisesPerformed where !seen.contains(exercise.id) {
                seen.insert(exercise.id)
                recent.append(exercise)
            }
        }

        let stalled = recent
            .filter { ProgressionEngine.isStalled(recommendation(for: $0, context: context)) }
            .map(\.name)

        return ProgressionEngine.deloadSuggestion(stalled: stalled)
    }

    /// Exercises in a finished session that just earned a load increase — the "you did it" moment.
    static func levelUps(after session: WorkoutSession, context: ModelContext) -> [(Exercise, ProgressionEngine.Recommendation)] {
        session.exercisesPerformed.compactMap { exercise in
            let recommendation = recommendation(for: exercise, context: context)
            guard recommendation.action == .addLoad || recommendation.action == .addTime else { return nil }
            return (exercise, recommendation)
        }
    }
}
