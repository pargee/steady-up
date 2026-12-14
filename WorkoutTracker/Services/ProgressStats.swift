import Foundation
import SwiftData

/// Everything the Progress tab plots. Derived from SetLog on read — no denormalised counters to
/// drift, and editing a session's history changes the charts immediately.
@MainActor
enum ProgressStats {

    struct WeekVolume: Identifiable, Equatable {
        var weekStart: Date
        var volume: Double
        var sessions: Int
        var sets: Int
        var id: Date { weekStart }
    }

    struct MuscleVolume: Identifiable, Equatable {
        var muscle: String
        var volume: Double
        var sets: Int
        var id: String { muscle }
    }

    /// One session's worth of a single exercise.
    struct ExercisePoint: Identifiable, Equatable {
        var date: Date
        /// The heaviest working set — the number you'd quote if someone asked what you're benching.
        var topWeight: Double
        /// Reps achieved at that top weight.
        var repsAtTopWeight: Int
        var volume: Double
        var id: Date { date }
    }

    struct PersonalRecords: Equatable {
        var heaviestWeight: Double = 0
        var repsAtHeaviest: Int = 0
        var bestSessionVolume: Double = 0
        var mostReps: Int = 0
    }

    // MARK: Sessions

    static func completedSessions(context: ModelContext) -> [WorkoutSession] {
        let descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        return ((try? context.fetch(descriptor)) ?? []).filter { !$0.isDeleted && $0.isComplete }
    }

    // MARK: Volume over time

    /// Volume per week, oldest first, including weeks you did nothing — a gap in the bars is
    /// information, and dropping empty weeks would quietly compress a lay-off out of the chart.
    static func weeklyVolume(weeks: Int = 8, context: ModelContext) -> [WeekVolume] {
        let calendar = Calendar.current
        let sessions = completedSessions(context: context)

        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: Date())?.start else { return [] }

        var buckets: [Date: (volume: Double, sessions: Int, sets: Int)] = [:]
        for offset in 0..<weeks {
            guard let start = calendar.date(byAdding: .weekOfYear, value: -offset, to: thisWeek) else { continue }
            buckets[start] = (0, 0, 0)
        }

        for session in sessions {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: session.date)?.start,
                  buckets[start] != nil
            else { continue }
            buckets[start]?.volume += session.totalVolume
            buckets[start]?.sessions += 1
            buckets[start]?.sets += session.completedSetCount
        }

        return buckets
            .map { WeekVolume(weekStart: $0.key, volume: $0.value.volume, sessions: $0.value.sessions, sets: $0.value.sets) }
            .sorted { $0.weekStart < $1.weekStart }
    }

    // MARK: Volume by muscle

    /// Where the work actually went, over a window. Sorted by magnitude — that's the question
    /// ("am I neglecting something?"), so the ranking IS the chart.
    static func muscleVolume(days: Int = 28, context: ModelContext) -> [MuscleVolume] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? .distantPast

        var totals: [String: (volume: Double, sets: Int)] = [:]
        for session in completedSessions(context: context) where session.date >= cutoff {
            for set in session.completedSets where !set.isWarmup {
                guard let exercise = set.exercise, !exercise.isDeleted else { continue }
                // volumeGroup, not muscleGroup: bench and incline both count as chest, or the
                // audit reports half your chest volume and you go add sets you don't need.
                let key = exercise.volumeGroup
                totals[key, default: (0, 0)].volume += set.volume
                totals[key, default: (0, 0)].sets += 1
            }
        }

        return totals
            .map { MuscleVolume(muscle: $0.key, volume: $0.value.volume, sets: $0.value.sets) }
            .sorted { $0.sets > $1.sets }
    }

    // MARK: Per exercise

    /// One point per session, oldest first. Warmups, calibration sets and finishers are excluded —
    /// a 20/20 finisher at half the weight would put a hole in your strength curve.
    static func series(for exercise: Exercise, context: ModelContext) -> [ExercisePoint] {
        var bySession: [UUID: (date: Date, sets: [SetLog])] = [:]

        for session in completedSessions(context: context) {
            let sets = session.completedSets.filter {
                $0.exercise?.id == exercise.id && !$0.isWarmup && !$0.isCalibration && !$0.isAccessory
            }
            guard !sets.isEmpty else { continue }
            bySession[session.id] = (session.date, sets)
        }

        return bySession.values
            .compactMap { entry -> ExercisePoint? in
                guard let top = entry.sets.max(by: { $0.weight < $1.weight }) else { return nil }
                // Best reps *at the top weight*, not best reps overall — otherwise a light back-off
                // set would look like a rep PR.
                let repsAtTop = entry.sets
                    .filter { $0.weight == top.weight }
                    .map(\.reps)
                    .max() ?? top.reps
                return ExercisePoint(
                    date: entry.date,
                    topWeight: top.weight,
                    repsAtTopWeight: repsAtTop,
                    volume: entry.sets.reduce(0) { $0 + $1.volume }
                )
            }
            .sorted { $0.date < $1.date }
    }

    static func records(for exercise: Exercise, context: ModelContext) -> PersonalRecords {
        let points = series(for: exercise, context: context)
        guard !points.isEmpty else { return PersonalRecords() }

        let heaviest = points.map(\.topWeight).max() ?? 0
        return PersonalRecords(
            heaviestWeight: heaviest,
            repsAtHeaviest: points.filter { $0.topWeight == heaviest }.map(\.repsAtTopWeight).max() ?? 0,
            bestSessionVolume: points.map(\.volume).max() ?? 0,
            mostReps: points.map(\.repsAtTopWeight).max() ?? 0
        )
    }

    /// Exercises with any logged history, most recently trained first.
    static func trainedExercises(context: ModelContext) -> [Exercise] {
        var seen: Set<UUID> = []
        var result: [Exercise] = []
        for session in completedSessions(context: context) {
            for exercise in session.exercisesPerformed where !seen.contains(exercise.id) {
                seen.insert(exercise.id)
                result.append(exercise)
            }
        }
        return result
    }
}
