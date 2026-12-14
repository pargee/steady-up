import Foundation
import SwiftData

/// One performed instance of a routine.
@Model
final class WorkoutSession {
    var id: UUID = UUID()
    var date: Date = Date()
    var startTime: Date?
    var endTime: Date?
    var notes: String?

    /// What the engine said about your training at the moment this session ended — e.g. the
    /// light-week suggestion. Stored on the session so it's still there in History months later,
    /// rather than being a card that flashes once on Today and is gone.
    var coachNote: String?

    /// Warmed up for *this session*. Deliberately per-session, not per-day: a second workout on the
    /// same afternoon needs its own warm-up, and keying this to the date told you you'd already
    /// done something you hadn't.
    var warmupDone: Bool = false

    /// Snapshotted so history still reads correctly if the routine is later edited or deleted.
    var routineName: String = ""
    var focusLabel: String = ""
    var variantRaw: String = SessionVariant.full.rawValue

    // Populated in Phase 4 from the linked Apple Watch strength workout.
    var linkedHealthWorkoutUUID: String?
    var avgHR: Double?
    var maxHR: Double?
    var activeEnergy: Double?

    /// True when `activeEnergy` is a MET *model* rather than something measured. A guess presented
    /// as a measurement is worse than no number at all, so nothing may display the energy without
    /// also honouring this flag.
    var energyIsEstimated: Bool = false

    /// UUID of the HKWorkout this session was written to, so a backfill can't write it twice.
    var healthKitUUID: String?
    var healthKitSyncedAt: Date?

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var routine: Routine?

    @Relationship(deleteRule: .cascade, inverse: \SetLog.session)
    var setLogs: [SetLog]?

    init(
        routine: Routine? = nil,
        date: Date = Date(),
        routineName: String = "",
        focusLabel: String = "",
        variant: SessionVariant = .full
    ) {
        self.id = UUID()
        self.routine = routine
        self.date = date
        self.startTime = Date()
        self.routineName = routineName
        self.focusLabel = focusLabel
        self.variantRaw = variant.rawValue
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    var variant: SessionVariant {
        get { SessionVariant(rawValue: variantRaw) ?? .full }
        set { variantRaw = newValue.rawValue }
    }

    /// A session is finished once it has an end time.
    var isComplete: Bool { endTime != nil }

    /// Only sets the user actually completed. Pending sets are dropped when a session is finished,
    /// but guard here too so an interrupted session never inflates history.
    ///
    /// The `isDeleted` guards are load-bearing, not defensive noise: SwiftUI re-renders a view one
    /// last time with a model that has just been deleted, and *reading any property* of a deleted
    /// SwiftData model traps. Discarding a session from the resume card hits exactly that path.
    var completedSets: [SetLog] {
        guard !isDeleted else { return [] }
        return (setLogs ?? [])
            .filter { !$0.isDeleted && $0.completedAt != nil }
            .sorted { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }
    }

    var completedSetCount: Int { completedSets.count }

    var durationSeconds: Int? {
        guard let startTime, let endTime else { return nil }
        return Int(endTime.timeIntervalSince(startTime))
    }

    /// Volume actually lifted. Warmups don't count as work; calibration sets do — they're
    /// excluded from *progression*, not from the work you did.
    var totalVolume: Double {
        completedSets
            .filter { !$0.isWarmup }
            .reduce(0) { $0 + $1.volume }
    }

    /// Distinct exercises performed, in the order they were first logged.
    var exercisesPerformed: [Exercise] {
        var seen: Set<UUID> = []
        var result: [Exercise] = []
        for log in completedSets {
            guard let exercise = log.exercise, !exercise.isDeleted, !seen.contains(exercise.id) else { continue }
            seen.insert(exercise.id)
            result.append(exercise)
        }
        return result
    }
}
