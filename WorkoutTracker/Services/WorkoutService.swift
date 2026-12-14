import Foundation
import SwiftData

/// Session lifecycle. Kept out of the views so the logging screen stays presentation-only.
@MainActor
enum WorkoutService {

    /// Starts a session and pre-creates a *pending* SetLog for every planned set.
    ///
    /// Pending rows (`completedAt == nil`) are what the logging screen binds to — the user
    /// adjusts weight/reps in place and taps once to log. Anything still pending at the end
    /// is discarded, so an abandoned session never inflates history.
    static func startSession(
        routine: Routine,
        focusLabel: String,
        variant: SessionVariant,
        context: ModelContext
    ) -> WorkoutSession {
        let session = WorkoutSession(
            routine: routine,
            routineName: routine.name,
            focusLabel: focusLabel,
            variant: variant
        )
        context.insert(session)

        var logs: [SetLog] = []
        for planned in routine.orderedExercises {
            guard let exercise = planned.exercise else { continue }

            // The progression engine decides what you're aiming for — the weight AND the reps.
            // Prefilling last session's numbers would leave you to do the double-progression
            // bookkeeping in your head, which is the whole thing the engine exists to remove.
            let recommendation = ProgressionService.recommendation(
                for: exercise,
                plannedRepLow: planned.repRangeLow,
                plannedRepHigh: planned.repRangeHigh,
                excluding: session,
                context: context
            )
            let isFirstTime = recommendation.action == .calibrate

            // The time-under-tension lever: when there's no load left to add, slow the eccentric.
            var tempo = planned.tempo
            if recommendation.eccentricDelta != 0 {
                tempo.eccentric += recommendation.eccentricDelta
            }

            for index in 1...max(planned.targetSets, 1) {
                let log = SetLog(
                    session: session,
                    exercise: exercise,
                    setIndex: index,
                    weight: recommendation.targetWeight,
                    loadValue: recommendation.targetLoadValue,
                    reps: planned.isTimed ? 0 : recommendation.targetReps,
                    durationSeconds: planned.isTimed ? (planned.workSeconds ?? 30) : nil,
                    tempoActual: tempo,
                    difficulty: .moderate,
                    isCalibration: isFirstTime && index == 1,
                    isAccessory: planned.isAccessory
                )
                // Remember the slot, not just the exercise: swapping the face pull for a rear-delt
                // raise must keep its place in the workout and its superset pairing.
                log.plannedOrder = planned.order
                log.supersetGroup = planned.supersetGroup
                context.insert(log)
                log.session = session
                logs.append(log)
            }
        }
        session.setLogs = logs

        #if DEBUG
        if DemoHistory.prefillLoadsRequested {
            DemoHistory.prefillLoads(in: session)
        }
        #endif

        try? context.save()
        return session
    }

    /// Most recent completed set of an exercise, for the "Last:" line and to prefill the load.
    /// Warmups and calibration sets are skipped — neither represents a working weight.
    static func lastPerformance(
        of exercise: Exercise,
        before session: WorkoutSession? = nil,
        context: ModelContext
    ) -> SetLog? {
        let exerciseID = exercise.id
        let currentSessionID = session?.id
        var descriptor = FetchDescriptor<SetLog>(
            predicate: #Predicate { log in
                log.exercise?.id == exerciseID
                    && log.completedAt != nil
                    && !log.isWarmup
                    && !log.isCalibration
            },
            sortBy: [SortDescriptor(\.completedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 8
        let logs = (try? context.fetch(descriptor)) ?? []
        // Exclude sets from the session in progress — "last" means last *time*.
        return logs.first { $0.session?.id != currentSessionID }
    }

    /// Adds one more set to an exercise mid-session ("add or trim sets freely").
    @discardableResult
    static func addSet(
        for exercise: Exercise,
        in session: WorkoutSession,
        context: ModelContext
    ) -> SetLog {
        let existing = (session.setLogs ?? []).filter { $0.exercise?.id == exercise.id }
        let template = existing.max { $0.setIndex < $1.setIndex }

        let log = SetLog(
            session: session,
            exercise: exercise,
            setIndex: (template?.setIndex ?? 0) + 1,
            weight: template?.weight ?? 0,
            loadValue: template?.loadValue,
            reps: template?.reps ?? exercise.defaultRepRangeLow,
            durationSeconds: template?.durationSeconds,
            tempoActual: template?.tempoActual ?? exercise.defaultTempo,
            isAccessory: template?.isAccessory ?? false
        )
        context.insert(log)
        log.session = session
        session.setLogs = (session.setLogs ?? []) + [log]
        try? context.save()
        return log
    }

    /// Drops an exercise from *today* — no bands, tweaked shoulder, out of time. Only the sets you
    /// haven't done yet: anything already logged stays in history, because you did it.
    ///
    /// The routine is untouched. This is a decision about today, not a change to the program.
    static func skipExercise(_ exercise: Exercise, in session: WorkoutSession, context: ModelContext) {
        let doomed = (session.setLogs ?? []).filter {
            $0.exercise?.id == exercise.id && !$0.isCompleted
        }
        for set in doomed {
            context.delete(set)
        }
        session.setLogs = (session.setLogs ?? []).filter { log in
            !doomed.contains { $0.id == log.id }
        }
        session.updatedAt = Date()
        try? context.save()
    }

    /// Swaps an exercise for another *for today*, keeping its slot in the plan — its position, its
    /// superset pairing, its set count. The new exercise gets its own recommendation, because its
    /// history is its own: a rear-delt raise knows nothing about your face pulls.
    static func swapExercise(
        _ exercise: Exercise,
        to replacement: Exercise,
        in session: WorkoutSession,
        context: ModelContext
    ) {
        let pending = (session.setLogs ?? []).filter {
            $0.exercise?.id == exercise.id && !$0.isCompleted
        }
        guard !pending.isEmpty else { return }

        let recommendation = recommendationFor(replacement, in: session, context: context)

        for set in pending {
            set.exercise = replacement
            set.weight = recommendation.targetWeight
            set.loadValue = recommendation.targetLoadValue
            set.reps = replacement.isTimed ? 0 : recommendation.targetReps
            set.durationSeconds = replacement.isTimed ? (set.durationSeconds ?? 30) : nil
            set.tempoActual = replacement.defaultTempo
            set.isCalibration = recommendation.action == .calibrate && set.setIndex == 1
            set.updatedAt = Date()
        }
        session.updatedAt = Date()
        try? context.save()
    }

    private static func recommendationFor(
        _ exercise: Exercise,
        in session: WorkoutSession,
        context: ModelContext
    ) -> ProgressionEngine.Recommendation {
        ProgressionService.recommendation(for: exercise, excluding: session, context: context)
    }

    static func log(_ set: SetLog, context: ModelContext) {
        set.completedAt = Date()
        set.updatedAt = Date()
        carryLoadForward(from: set)
        try? context.save()
        Haptics.logged()
    }

    /// Carries the load you just used into the later sets of the same exercise.
    ///
    /// Without this, a first-ever exercise (no history to prefill from) starts every set at zero
    /// and you'd re-dial the weight three times. Only untouched sets are filled — if you've
    /// already dialled a later set yourself, that choice is left alone.
    private static func carryLoadForward(from set: SetLog) {
        guard let session = set.session, let exerciseID = set.exercise?.id else { return }

        let later = (session.setLogs ?? []).filter {
            $0.exercise?.id == exerciseID
                && $0.completedAt == nil
                && $0.setIndex > set.setIndex
        }

        for pending in later {
            if pending.weight == 0, set.weight != 0 {
                pending.weight = set.weight
                pending.updatedAt = Date()
            }
            if pending.loadValue == nil, let load = set.loadValue {
                pending.loadValue = load
                pending.updatedAt = Date()
            }
        }
    }

    static func unlog(_ set: SetLog, context: ModelContext) {
        set.completedAt = nil
        set.updatedAt = Date()
        try? context.save()
    }

    static func delete(_ set: SetLog, context: ModelContext) {
        context.delete(set)
        try? context.save()
    }

    /// Ends the session: drops untouched pending sets, and drops the session itself if nothing
    /// was logged at all (so a mis-tapped Start doesn't litter history).
    /// - Returns: true if the session was kept.
    @discardableResult
    static func finish(_ session: WorkoutSession, context: ModelContext) -> Bool {
        for set in session.setLogs ?? [] where set.completedAt == nil {
            context.delete(set)
        }

        guard !session.completedSets.isEmpty else {
            context.delete(session)
            try? context.save()
            return false
        }

        session.endTime = Date()
        session.updatedAt = Date()
        try? context.save()

        // The session is only now part of history — recompute what it means for next time.
        ProgressionService.refreshStates(after: session, context: context)

        // Step the rotation forward, but only if this was the workout it was pointing at. A one-off
        // pick from the list leaves your place untouched (advance(afterCompletedFocus:) no-ops).
        if let schedule = (try? context.fetch(FetchDescriptor<WeeklySchedule>()))?
            .first(where: { $0.isActive }) ?? (try? context.fetch(FetchDescriptor<WeeklySchedule>()))?.first {
            schedule.advance(afterCompletedFocus: session.focusLabel)
            try? context.save()
        }

        // Capture the coaching read at this moment, so History still shows it later.
        if let deload = ProgressionService.deloadSuggestion(context: context) {
            session.coachNote = deload.note
            try? context.save()
        }

        // A checkpoint after every workout, so the last known-good state is never more than one
        // session behind — and you never have to remember to make one.
        BackupService.snapshot(reason: "After \(session.focusLabel.isEmpty ? session.routineName : session.focusLabel)", context: context)

        // Straight into Health, if you've already said yes. This never prompts — being asked for
        // permission the moment you rack the weights is not a thing anyone wants.
        if HealthKitService.shared.canWriteWorkouts {
            Task { @MainActor in
                // The Watch's own workout beats our estimate every time: it has your heart rate, and
                // ours would be a second workout for the same hour. Only write our own if it isn't there.
                let linked = await HealthKitService.shared.linkWatchWorkout(for: session, context: context)
                if !linked {
                    let body = BodyMetrics.resolve(healthKit: await HealthKitService.shared.body())
                    try? await HealthKitService.shared.save(session, body: body, context: context)
                }
            }
        }

        // You trained. Don't nag about today — and tell me on the way to the next session if the
        // engine says something went up.
        NotificationService.cancelToday()
        let headlines = ProgressionService.levelUps(after: session, context: context)
            .filter { $0.1.action == .addLoad }
            .map { "\($0.0.name) \($0.1.headline)" }
        let nextDay = NotificationService.nextTrainingDay(after: Date(), context: context)
        Task { await NotificationService.scheduleLevelUp(headlines: headlines, on: nextDay) }

        Haptics.success()
        return true
    }

    /// Abandon without saving anything.
    ///
    /// Deletes the sets explicitly rather than leaning on the cascade: a cascade-deleted child is
    /// invalidated but still reports `isDeleted == false`, so anything that reads it afterwards
    /// traps. Deleting them directly keeps the store consistent under us.
    static func discard(_ session: WorkoutSession, context: ModelContext) {
        for set in session.setLogs ?? [] {
            context.delete(set)
        }
        session.setLogs = []
        context.delete(session)
        try? context.save()
    }
}
