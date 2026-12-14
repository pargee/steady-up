import Foundation
import SwiftData

/// A library item — preset (from seed.json) or user-created.
///
/// CloudKit compatibility: no `.unique` constraints, every attribute defaulted,
/// every relationship optional. Enums are persisted as their raw strings so the
/// CloudKit schema stays primitive.
@Model
final class Exercise {
    var id: UUID = UUID()
    /// Stable identifier from seed.json (e.g. "db-bench-press"). Nil for custom exercises.
    /// Not a `.unique` attribute — uniqueness is enforced by the importer, not the store,
    /// because CloudKit doesn't support unique constraints.
    var seedID: String?
    var name: String = ""
    var muscleGroup: String = ""
    var equipment: String?
    var isCustom: Bool = false
    var isArchived: Bool = false

    var defaultRepRangeLow: Int = 8
    var defaultRepRangeHigh: Int = 12
    var defaultTempo: Tempo = Tempo.standard

    var illustrationRef: String?
    var demoURL: String?
    var formCues: [String] = []
    var notes: String?

    var isUnilateral: Bool = false
    /// Isolation lifts get wider rep ranges — see the small-increment fix in PROJECT-PLAN §4.
    var isIsolation: Bool = false
    /// Timed work (rope intervals, carries, planks) logs seconds, not reps.
    var isTimed: Bool = false
    var isWarmupMove: Bool = false

    // MARK: Guided-session timings
    //
    // These pace the guided set. Note `repResetSeconds` is an *unloaded* beat between reps and is
    // deliberately NOT part of `Tempo` — a tempo hold is under tension (it's stimulus), a reset is
    // a mini-rest (it sheds tension). Conflating them would quietly undermine the slow-tempo work.

    /// Unloaded pause between reps. 0 where continuous tension is the point (lateral raise),
    /// 2–3 where the movement genuinely re-sets (ab rollout, RDL).
    var repResetSeconds: Int = 1
    /// Unilateral only: time to physically swap sides.
    var sideSwitchSeconds: Int = 8
    /// Transition *into* this exercise — bench angle changes and door anchors cost more.
    var setupSeconds: Int = 45
    /// Rest after a set (or after a full superset round).
    var restSeconds: Int = 60

    var loadTypeRaw: String = LoadType.dumbbell.rawValue

    // MARK: Where the rep starts, and what to call each half of it
    //
    // The engine used to open every rep with the eccentric. That's right for a bench press (you
    // start locked out, so you go down first) and WRONG for a curl (you start with the arm
    // straight — the first move is up). It was teaching the rep backwards on 20 of the 32
    // exercises in the library.

    /// True when the movement begins in the stretched position and the FIRST half of the rep is the
    /// lift: curls, rows, raises, presses from the shoulder.
    var startsAtBottom: Bool = false
    /// What the lifting half is called on this movement — "PRESS", "PULL", "CURL", "ROW".
    /// "UP" is wrong for a lat pulldown, where the concentric goes down.
    var concentricWord: String = "UP"
    /// What the lowering half is called — "LOWER", "RELEASE", "ROLL OUT".
    var eccentricWord: String = "DOWN"
    /// Where to be when the count-in ends: "Standing tall, arm straight, dumbbell at your side."
    var startCue: String = ""

    /// Seed IDs of exercises that train the same thing with different kit — the fallbacks
    /// PROGRAM.md already names (band face pull -> chest-supported rear-delt raise, band lat
    /// pulldown -> DB pullover). Data, so the app can offer them when your bands haven't arrived.
    var alternativeSeedIDs: [String] = []

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    /// Nullify, not cascade: deleting an exercise must not silently erase the sets you already
    /// logged against it. Retire a library item with `isArchived` instead of deleting it.
    @Relationship(inverse: \SetLog.exercise)
    var setLogs: [SetLog]?

    /// Progression state is derived, so it can go with the exercise.
    @Relationship(deleteRule: .cascade, inverse: \ProgressionState.exercise)
    var progressionStates: [ProgressionState]?

    /// Inverse for RoutineExercise.exercise — required for CloudKit.
    @Relationship(inverse: \RoutineExercise.exercise)
    var routineExercises: [RoutineExercise]?

    init(
        seedID: String? = nil,
        name: String = "",
        muscleGroup: String = "",
        equipment: String? = nil,
        isCustom: Bool = false,
        defaultRepRangeLow: Int = 8,
        defaultRepRangeHigh: Int = 12,
        defaultTempo: Tempo = .standard,
        demoURL: String? = nil,
        formCues: [String] = [],
        isUnilateral: Bool = false,
        isIsolation: Bool = false,
        isTimed: Bool = false,
        isWarmupMove: Bool = false,
        loadType: LoadType = .dumbbell,
        startsAtBottom: Bool = false,
        concentricWord: String = "UP",
        eccentricWord: String = "DOWN",
        startCue: String = "",
        alternativeSeedIDs: [String] = [],
        repResetSeconds: Int = 1,
        sideSwitchSeconds: Int = 8,
        setupSeconds: Int = 45,
        restSeconds: Int = 60
    ) {
        self.id = UUID()
        self.seedID = seedID
        self.name = name
        self.muscleGroup = muscleGroup
        self.equipment = equipment
        self.isCustom = isCustom
        self.defaultRepRangeLow = defaultRepRangeLow
        self.defaultRepRangeHigh = defaultRepRangeHigh
        self.defaultTempo = defaultTempo
        self.demoURL = demoURL
        self.formCues = formCues
        self.isUnilateral = isUnilateral
        self.isIsolation = isIsolation
        self.isTimed = isTimed
        self.isWarmupMove = isWarmupMove
        self.loadTypeRaw = loadType.rawValue
        self.startsAtBottom = startsAtBottom
        self.concentricWord = concentricWord
        self.eccentricWord = eccentricWord
        self.startCue = startCue
        self.alternativeSeedIDs = alternativeSeedIDs
        self.repResetSeconds = repResetSeconds
        self.sideSwitchSeconds = sideSwitchSeconds
        self.setupSeconds = setupSeconds
        self.restSeconds = restSeconds
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    var loadType: LoadType {
        get { LoadType(rawValue: loadTypeRaw) ?? .dumbbell }
        set { loadTypeRaw = newValue.rawValue }
    }

    /// Human-readable muscle group ("chest_upper" → "Chest Upper").
    var muscleGroupLabel: String {
        muscleGroup
            .split(separator: "_")
            .map { $0.capitalized }
            .joined(separator: " ")
    }

    /// The bucket this exercise's sets count toward when auditing weekly volume.
    ///
    /// Coarser than `muscleGroup` on purpose: an incline press is an *emphasis*, not a different
    /// muscle, so counting `chest` and `chest_upper` as separate rows made the bench and the incline
    /// press not add up — chest looked half-trained when it wasn't. Delts stay split, because side
    /// delts are a priority muscle here and burying them inside "shoulders" would hide them.
    var volumeGroup: String {
        switch muscleGroup {
        case "chest", "chest_upper": "Chest"
        case "back", "lats": "Back"
        case "side_delts": "Side delts"
        case "rear_delts": "Rear delts"
        case "shoulders": "Shoulders"
        case "conditioning": "Conditioning"
        default: muscleGroupLabel
        }
    }
}
