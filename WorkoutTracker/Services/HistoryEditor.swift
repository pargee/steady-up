import Foundation
import SwiftData

/// Corrections to sessions that are already in the books.
///
/// The whole point of this type is the last line of every method: **re-run the progression engine.**
/// A logged set isn't just a record, it's an input — the cached `ProgressionState` (clean streak,
/// hard streak, next target) was computed from the number you're now changing. Editing the row
/// without recomputing would leave the app confidently recommending a weight derived from data it
/// no longer holds, and the disagreement would be invisible.
///
/// State is recomputed from the exercise's full history rather than nudged, so an edit and an
/// un-edit land in exactly the same place.
@MainActor
enum HistoryEditor {

    static func update(
        _ setLog: SetLog,
        weight: Double,
        loadValue: Double?,
        reps: Int,
        durationSeconds: Int?,
        difficulty: Difficulty,
        tempoHeld: Bool,
        context: ModelContext
    ) {
        let exercise = setLog.exercise

        setLog.weight = weight
        setLog.loadValue = loadValue
        setLog.reps = reps
        setLog.durationSeconds = durationSeconds
        setLog.difficulty = difficulty
        setLog.tempoHeld = tempoHeld
        setLog.updatedAt = Date()
        setLog.session?.updatedAt = Date()

        try? context.save()
        recompute(exercise, context: context)
    }

    /// Removes a set you didn't do. Its siblings keep their own numbers but are renumbered so the
    /// session doesn't read "Set 1, Set 3".
    static func delete(_ setLog: SetLog, context: ModelContext) {
        let exercise = setLog.exercise
        let session = setLog.session
        let deletedID = setLog.id

        context.delete(setLog)
        session?.setLogs = (session?.setLogs ?? []).filter { $0.id != deletedID }
        session?.updatedAt = Date()

        if let exercise, let session {
            let siblings = session.completedSets
                .filter { $0.exercise?.id == exercise.id }
                .sorted { $0.setIndex < $1.setIndex }
            for (offset, sibling) in siblings.enumerated() {
                sibling.setIndex = offset + 1
            }
        }

        try? context.save()
        recompute(exercise, context: context)
    }

    /// Deletes a whole session — a mis-tap, a duplicate, a workout you logged twice.
    ///
    /// Children are deleted explicitly rather than left to the cascade: a cascade-deleted SwiftData
    /// model is invalidated but still reports `isDeleted == false`, so any view that re-renders with
    /// it traps on the next property read.
    static func delete(session: WorkoutSession, context: ModelContext) {
        let touched = session.exercisesPerformed

        for setLog in session.setLogs ?? [] {
            context.delete(setLog)
        }
        session.setLogs = []
        context.delete(session)
        try? context.save()

        ProgressionService.refreshStates(for: touched, context: context)
    }

    private static func recompute(_ exercise: Exercise?, context: ModelContext) {
        guard let exercise, !exercise.isDeleted else { return }
        ProgressionService.refreshStates(for: [exercise], context: context)
    }
}
