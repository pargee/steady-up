import Foundation
import SwiftData
import Testing

@testable import WorkoutTracker

/// Editing history is only meaningful if it changes what the app tells you to do next.
/// These tests assert the *consequence* of an edit, not that the row changed.
@MainActor
struct HistoryEditorTests {

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Exercise.self, Routine.self, RoutineExercise.self, DayTemplate.self,
            WeeklySchedule.self, WorkoutSession.self, SetLog.self, ProgressionState.self,
            CardioActivity.self, ProgressPhoto.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    /// Logs a finished session of `count` identical sets.
    @discardableResult
    private func logSession(
        exercise: Exercise,
        weight: Double,
        reps: Int,
        difficulty: Difficulty,
        tempoHeld: Bool = true,
        count: Int = 3,
        context: ModelContext
    ) -> WorkoutSession {
        let session = WorkoutSession(routineName: "Upper A", focusLabel: "Upper A")
        context.insert(session)
        var logs: [SetLog] = []
        for index in 1...count {
            let log = SetLog(
                session: session,
                exercise: exercise,
                setIndex: index,
                weight: weight,
                reps: reps,
                tempoActual: exercise.defaultTempo,
                difficulty: difficulty
            )
            log.tempoHeld = tempoHeld
            log.completedAt = Date()
            context.insert(log)
            log.session = session
            logs.append(log)
        }
        session.setLogs = logs
        session.endTime = Date()
        try? context.save()
        ProgressionService.refreshStates(after: session, context: context)
        return session
    }

    private func seedExercise(_ context: ModelContext) -> Exercise {
        let exercise = Exercise(
            name: "DB Bench Press",
            muscleGroup: "chest",
            defaultRepRangeLow: 8,
            defaultRepRangeHigh: 12,
            loadType: .dumbbell
        )
        context.insert(exercise)
        return exercise
    }

    @Test("Correcting the weight moves the next recommendation with it")
    func editWeightMovesRecommendation() throws {
        let context = try makeContext()
        let exercise = seedExercise(context)

        // Logged at 30 lb — but you were actually holding 25s.
        logSession(exercise: exercise, weight: 30, reps: 10, difficulty: .moderate, context: context)
        #expect(ProgressionService.recommendation(for: exercise, context: context).targetWeight == 30)

        for setLog in (try context.fetch(FetchDescriptor<SetLog>())) {
            HistoryEditor.update(
                setLog,
                weight: 25,
                loadValue: nil,
                reps: setLog.reps,
                durationSeconds: nil,
                difficulty: setLog.difficulty,
                tempoHeld: setLog.tempoHeld,
                context: context
            )
        }

        // The engine must now be reasoning about 25s. If it still says 30, the correction was
        // cosmetic and the app is confidently wrong.
        #expect(ProgressionService.recommendation(for: exercise, context: context).targetWeight == 25)
    }

    @Test("Fixing a mis-tapped 'hard' rating unblocks progression")
    func editDifficultyUnblocksProgression() throws {
        let context = try makeContext()
        let exercise = seedExercise(context)

        // Top of the range, but fat-fingered as hard — which stalls you.
        logSession(exercise: exercise, weight: 30, reps: 12, difficulty: .hard, context: context)
        #expect(ProgressionService.recommendation(for: exercise, context: context).action != .consolidate)

        let firstSet = try context.fetch(FetchDescriptor<SetLog>())
            .sorted { $0.setIndex < $1.setIndex }[0]
        HistoryEditor.update(
            firstSet,
            weight: firstSet.weight,
            loadValue: nil,
            reps: firstSet.reps,
            durationSeconds: nil,
            difficulty: .moderate,
            tempoHeld: true,
            context: context
        )

        // 12 clean reps at the top of the range, rated moderate: that's a consolidation session.
        let after = ProgressionService.recommendation(for: exercise, context: context)
        #expect(after.action == .consolidate)
    }

    @Test("Deleting a set renumbers the ones that remain")
    func deleteSetRenumbers() throws {
        let context = try makeContext()
        let exercise = seedExercise(context)
        let session = logSession(exercise: exercise, weight: 30, reps: 10, difficulty: .moderate, context: context)

        let middle = session.completedSets.first { $0.setIndex == 2 }
        try #require(middle != nil)
        HistoryEditor.delete(middle!, context: context)

        let remaining = session.completedSets.sorted { $0.setIndex < $1.setIndex }
        #expect(remaining.count == 2)
        // Not "Set 1, Set 3".
        #expect(remaining.map(\.setIndex) == [1, 2])
    }

    @Test("Deleting a session removes its sets and forgets what they implied")
    func deleteSessionClearsHistory() throws {
        let context = try makeContext()
        let exercise = seedExercise(context)
        let session = logSession(exercise: exercise, weight: 30, reps: 10, difficulty: .moderate, context: context)

        HistoryEditor.delete(session: session, context: context)

        #expect((try context.fetch(FetchDescriptor<SetLog>())).isEmpty)
        #expect((try context.fetch(FetchDescriptor<WorkoutSession>())).isEmpty)
        // With no history left, the exercise is back to needing a calibration set.
        #expect(ProgressionService.recommendation(for: exercise, context: context).action == .calibrate)
    }
}
