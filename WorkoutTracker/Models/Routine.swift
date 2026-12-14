import Foundation
import SwiftData

/// A reusable day plan. Each DayTemplate owns two of these — a Full and an Express variant.
@Model
final class Routine {
    var id: UUID = UUID()
    var name: String = ""
    var notes: String?
    var order: Int = 0
    var variantRaw: String = SessionVariant.full.rawValue
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \RoutineExercise.routine)
    var exercises: [RoutineExercise]?

    // CloudKit requires every relationship to have an inverse. DayTemplate points here twice
    // (Full and Express), so each edge needs its own back-reference.
    @Relationship(inverse: \DayTemplate.routineFull)
    var dayAsFull: DayTemplate?

    @Relationship(inverse: \DayTemplate.routineExpress)
    var dayAsExpress: DayTemplate?

    /// Nullify (the default), not cascade: deleting a routine — which a seed bump does — must
    /// never take past sessions with it. Sessions snapshot their own name/focus for that reason.
    @Relationship(inverse: \WorkoutSession.routine)
    var sessions: [WorkoutSession]?

    init(name: String = "", notes: String? = nil, order: Int = 0, variant: SessionVariant = .full) {
        self.id = UUID()
        self.name = name
        self.notes = notes
        self.order = order
        self.variantRaw = variant.rawValue
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    var variant: SessionVariant {
        get { SessionVariant(rawValue: variantRaw) ?? .full }
        set { variantRaw = newValue.rawValue }
    }

    /// Relationships are unordered in SwiftData (and must be, for CloudKit) — sort on read.
    var orderedExercises: [RoutineExercise] {
        (exercises ?? []).sorted { $0.order < $1.order }
    }

    var isEmpty: Bool { (exercises ?? []).isEmpty }
}

/// An exercise as *planned* inside a routine (vs. SetLog, which is what actually happened).
@Model
final class RoutineExercise {
    var id: UUID = UUID()
    var order: Int = 0
    var targetSets: Int = 3
    var repRangeLow: Int = 8
    var repRangeHigh: Int = 12
    var tempo: Tempo = Tempo.standard
    var restSeconds: Int = 90
    /// Finishers like the 20/20 slow set — logged, but excluded from progression math.
    var isAccessory: Bool = false
    /// Superset label ("A", "B", …). Exercises sharing a label are performed back-to-back.
    var supersetGroup: String?
    /// Timed work: seconds per set/round instead of a rep target.
    var workSeconds: Int?
    var rounds: Int?
    var restBetweenRoundsSeconds: Int?
    var notes: String?
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var exercise: Exercise?
    var routine: Routine?

    init(
        exercise: Exercise? = nil,
        order: Int = 0,
        targetSets: Int = 3,
        repRangeLow: Int = 8,
        repRangeHigh: Int = 12,
        tempo: Tempo = .standard,
        restSeconds: Int = 90,
        isAccessory: Bool = false,
        supersetGroup: String? = nil,
        workSeconds: Int? = nil,
        rounds: Int? = nil,
        restBetweenRoundsSeconds: Int? = nil
    ) {
        self.id = UUID()
        self.exercise = exercise
        self.order = order
        self.targetSets = targetSets
        self.repRangeLow = repRangeLow
        self.repRangeHigh = repRangeHigh
        self.tempo = tempo
        self.restSeconds = restSeconds
        self.isAccessory = isAccessory
        self.supersetGroup = supersetGroup
        self.workSeconds = workSeconds
        self.rounds = rounds
        self.restBetweenRoundsSeconds = restBetweenRoundsSeconds
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    var displayName: String { exercise?.name ?? "Exercise" }

    var isTimed: Bool { exercise?.isTimed ?? false }

    /// "3 × 8–12", "9 rounds · 30s/15s", "3 × 40s".
    var prescription: String {
        if let rounds {
            let work = workSeconds.map { "\($0)s" } ?? ""
            let rest = restBetweenRoundsSeconds.map { "/\($0)s" } ?? ""
            return "\(rounds) rounds · \(work)\(rest)"
        }
        if isTimed, let workSeconds {
            return "\(targetSets) × \(workSeconds)s"
        }
        return "\(targetSets) × \(repRangeLow)–\(repRangeHigh)"
    }
}
