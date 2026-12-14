import Foundation
import SwiftData
import Testing

@testable import WorkoutTracker

/// A backup is only worth having if restoring it puts the *engine* back, not just the rows.
@MainActor
struct BackupServiceTests {

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: AppSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = ModelContext(container)
        SeedImporter.importIfNeeded(context: context, bundle: .main)
        return context
    }

    /// Each test gets its own snapshot directory — they'd otherwise see each other's files.
    private func cleanDirectory() {
        for snapshot in BackupService.list() {
            BackupService.delete(snapshot)
        }
    }

    private func bench(_ context: ModelContext) throws -> Exercise {
        let exercises = try context.fetch(FetchDescriptor<Exercise>())
        return try #require(exercises.first { $0.seedID == "db-bench-press" })
    }

    @discardableResult
    private func logBench(weight: Double, reps: Int, context: ModelContext) throws -> WorkoutSession {
        let schedule = try #require(try context.fetch(FetchDescriptor<WeeklySchedule>()).first)
        let monday = try #require(schedule.day(for: .monday))
        let routine = try #require(monday.routineFull)

        let session = WorkoutService.startSession(
            routine: routine, focusLabel: "Upper A", variant: .full, context: context
        )
        for setLog in (session.setLogs ?? []).filter({ $0.exercise?.seedID == "db-bench-press" }) {
            setLog.weight = weight
            setLog.reps = reps
            setLog.difficulty = .moderate
            setLog.tempoHeld = true
            setLog.isCalibration = false
            WorkoutService.log(setLog, context: context)
        }
        WorkoutService.finish(session, context: context)
        return session
    }

    @Test("Finishing a workout leaves a snapshot behind, unasked")
    func snapshotTakenOnFinish() throws {
        cleanDirectory()
        let context = try makeContext()

        try logBench(weight: 30, reps: 10, context: context)

        let snapshots = BackupService.list()
        #expect(snapshots.count >= 1)
        #expect(snapshots.first?.sessionCount == 1)
        cleanDirectory()
    }

    /// The scenario this whole feature exists for: a wrong number gets in, the engine builds on it,
    /// and you want the old state back — recommendation included.
    @Test("Rolling back restores what the engine recommends, not just the rows")
    func restoreRebuildsProgression() throws {
        cleanDirectory()
        let context = try makeContext()
        let exercise = try bench(context)

        try logBench(weight: 30, reps: 10, context: context)
        let goodSnapshot = try #require(BackupService.list().first)
        let goodRecommendation = ProgressionService.recommendation(for: exercise, context: context)

        // Now the mistake: a session logged at a weight you never lifted.
        try logBench(weight: 75, reps: 12, context: context)
        #expect(ProgressionService.recommendation(for: exercise, context: context).targetWeight == 75)

        let result = try BackupService.restore(from: goodSnapshot.url, context: context)

        #expect(result.sessions == 1)
        #expect(result.orphanedSets == 0)
        #expect(try context.fetch(FetchDescriptor<WorkoutSession>()).count == 1)

        // The rows came back — and so did the recommendation derived from them.
        let after = ProgressionService.recommendation(for: exercise, context: context)
        #expect(after.targetWeight == goodRecommendation.targetWeight)
        #expect(after.targetReps == goodRecommendation.targetReps)
        #expect(after.action == goodRecommendation.action)
        cleanDirectory()
    }

    @Test("Restoring is itself undoable — it snapshots the state it's about to replace")
    func restoreSnapshotsFirst() throws {
        cleanDirectory()
        let context = try makeContext()

        try logBench(weight: 30, reps: 10, context: context)
        let first = try #require(BackupService.list().first)
        try logBench(weight: 35, reps: 10, context: context)

        let before = BackupService.list().count
        try BackupService.restore(from: first.url, context: context)

        let after = BackupService.list()
        #expect(after.count == before + 1)
        #expect(after.first?.reason == "Before restore")
        // And that safety snapshot holds the two-workout state we just walked away from.
        #expect(after.first?.sessionCount == 2)
        cleanDirectory()
    }

    @Test("A snapshot survives a round trip with its sets intact")
    func roundTripPreservesSetDetail() throws {
        cleanDirectory()
        let context = try makeContext()

        try logBench(weight: 32.5, reps: 11, context: context)
        let snapshot = try #require(BackupService.list().first)

        let sets = try context.fetch(FetchDescriptor<SetLog>())
            .filter { $0.exercise?.seedID == "db-bench-press" && $0.completedAt != nil }
        let originalCount = sets.count

        try BackupService.restore(from: snapshot.url, context: context)

        let restored = try context.fetch(FetchDescriptor<SetLog>())
            .filter { $0.exercise?.seedID == "db-bench-press" && $0.completedAt != nil }
            .sorted { $0.setIndex < $1.setIndex }

        #expect(restored.count == originalCount)
        #expect(restored.allSatisfy { $0.weight == 32.5 })
        #expect(restored.allSatisfy { $0.reps == 11 })
        #expect(restored.allSatisfy { $0.tempoHeld })
        #expect(restored.first?.exercise?.seedID == "db-bench-press")
        cleanDirectory()
    }
}
