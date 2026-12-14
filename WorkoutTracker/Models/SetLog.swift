import Foundation
import SwiftData

/// One performed set — the atomic record everything else is derived from.
///
/// A row is created up-front for each planned set and stays *pending* (`completedAt == nil`)
/// until the user logs it. Pending rows are discarded when the session is finished.
@Model
final class SetLog {
    var id: UUID = UUID()
    var setIndex: Int = 1

    var weight: Double = 0
    /// Vest lb / band level where the load isn't a dumbbell weight.
    var loadValue: Double?
    var reps: Int = 0
    /// Timed work (carries, planks, rope intervals) logs seconds instead of reps.
    var durationSeconds: Int?

    var tempoActual: Tempo?
    /// The clean-rep gate: a set only counts toward a weight increase if the tempo held.
    /// Defaults to true — one tap says it broke.
    var tempoHeld: Bool = true
    var difficultyRaw: String = Difficulty.moderate.rawValue

    var isWarmup: Bool = false
    /// First-time-on-an-exercise calibration sets are logged but excluded from progression.
    var isCalibration: Bool = false
    /// Finisher/accessory sets (e.g. the 20/20 slow set) are excluded from progression too.
    var isAccessory: Bool = false

    // MARK: The slot this set occupies in the day's plan
    //
    // Snapshotted from the RoutineExercise, so the plan survives the exercise being *swapped* —
    // no bands today, so the face pull becomes a rear-delt raise. Without this the guided run
    // rebuilds its plan by matching the routine's exercise, and a swapped-in exercise would
    // simply vanish from the workout.

    /// Position in the day (the RoutineExercise's order).
    var plannedOrder: Int = 0
    /// Superset label at that position, if any.
    var supersetGroup: String?

    /// Nil until the user logs the set.
    var completedAt: Date?
    var hrAtSet: Double?
    var notes: String?

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    var session: WorkoutSession?
    var exercise: Exercise?

    init(
        session: WorkoutSession? = nil,
        exercise: Exercise? = nil,
        setIndex: Int = 1,
        weight: Double = 0,
        loadValue: Double? = nil,
        reps: Int = 0,
        durationSeconds: Int? = nil,
        tempoActual: Tempo? = nil,
        tempoHeld: Bool = true,
        difficulty: Difficulty = .moderate,
        isWarmup: Bool = false,
        isCalibration: Bool = false,
        isAccessory: Bool = false
    ) {
        self.id = UUID()
        self.session = session
        self.exercise = exercise
        self.setIndex = setIndex
        self.weight = weight
        self.loadValue = loadValue
        self.reps = reps
        self.durationSeconds = durationSeconds
        self.tempoActual = tempoActual
        self.tempoHeld = tempoHeld
        self.difficultyRaw = difficulty.rawValue
        self.isWarmup = isWarmup
        self.isCalibration = isCalibration
        self.isAccessory = isAccessory
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    var difficulty: Difficulty {
        get { Difficulty(rawValue: difficultyRaw) ?? .moderate }
        set { difficultyRaw = newValue.rawValue }
    }

    var isCompleted: Bool { completedAt != nil }

    /// Weight × reps. Timed and bodyweight work contributes no load volume.
    var volume: Double { weight * Double(reps) }

    /// The load actually carried — `loadValue` for bands/vest, `weight` for dumbbells.
    var effectiveLoad: Double {
        switch exercise?.loadType ?? .dumbbell {
        case .band, .vestBodyweight: loadValue ?? weight
        case .dumbbell: weight
        case .bodyweight: 0
        }
    }

    /// "30 lb × 12", "Level 3 × 15", "40s".
    var summary: String {
        let loadType = exercise?.loadType ?? .dumbbell
        let work = durationSeconds.map { "\($0)s" } ?? "\(reps) reps"
        switch loadType {
        case .bodyweight:
            return work
        case .band:
            let level = loadValue.map { "Level \(Int($0))" } ?? "Band"
            return "\(level) × \(work)"
        case .dumbbell, .vestBodyweight:
            return "\(weight.clean) \(loadType.loadUnit) × \(work)"
        }
    }
}

extension Double {
    /// Drops the ".0" on whole weights: 30.0 → "30", 32.5 → "32.5".
    var clean: String {
        self == rounded() ? String(Int(self)) : String(format: "%.1f", self)
    }
}
