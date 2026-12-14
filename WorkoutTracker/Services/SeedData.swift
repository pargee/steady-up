import Foundation

/// Codable mirror of `Resources/seed.json`. Kept separate from the SwiftData models so the
/// on-disk seed format can drift from the store schema without breaking either one.
struct SeedData: Codable {
    var seedVersion: Int
    var defaults: Defaults
    var exercises: [SeedExercise]
    var warmup: SeedWarmup?
    var weeklyTemplate: SeedWeeklyTemplate

    /// The warmup is the same every lifting day and has no home in the data model
    /// (DayTemplate owns no warmup relationship), so it's read straight from the bundle
    /// as static content rather than persisted.
    struct SeedWarmup: Codable {
        var label: String
        var steps: [SeedWarmupStep]
    }

    struct SeedWarmupStep: Codable, Identifiable {
        var name: String?
        var exerciseId: String?
        var detail: String

        var id: String { (name ?? exerciseId ?? "") + detail }
    }

    struct Defaults: Codable {
        var tempo: [Int]
        var weightIncrementPerHandLb: Double
        var restSecondsCompound: Int
        var restSecondsIsolation: Int
        var countInSeconds: Int?
        /// A1 → A2 inside a superset: just long enough to swap dumbbells, not a rest.
        var supersetSwapSeconds: Int?
        /// Audible warning before a transition auto-starts the next exercise.
        var getReadyWarningSeconds: Int?
    }

    struct SeedExercise: Codable {
        var id: String
        var name: String
        var muscleGroup: String
        var loadType: String
        var isUnilateral: Bool
        var isIsolation: Bool
        var repLow: Int
        var repHigh: Int
        var tempo: [Int]
        var formCues: [String]?
        var demoQuery: String?
        var isTimed: Bool?
        var isWarmupMove: Bool?

        /// Same-purpose substitutes when you don't have the kit (seed v7).
        var alternatives: [String]?

        /// Where the rep starts, and what each half is called (seed v8).
        var startPosition: String?      // "top" | "bottom"
        var concentricWord: String?
        var eccentricWord: String?
        var startCue: String?

        // Guided-session timings (seed v3).
        var repResetSec: Int?
        var sideSwitchSec: Int?
        var setupSec: Int?
        var restSec: Int?
    }

    struct SeedWeeklyTemplate: Codable {
        var days: [SeedDay]
    }

    struct SeedDay: Codable {
        var weekday: String
        var focusLabel: String
        var isBonus: Bool
        var full: [SeedRoutineItem]
        var express: [SeedRoutineItem]
    }

    /// A planned exercise inside a day. Most fields are optional because timed work
    /// (rope intervals, carries, planks) uses rounds/seconds instead of sets and reps.
    struct SeedRoutineItem: Codable {
        var exerciseId: String
        var sets: Int?
        var repLow: Int?
        var repHigh: Int?
        var superset: String?
        var rounds: Int?
        var workSec: Int?
        var restSec: Int?
    }

    static func load(from bundle: Bundle = .main) throws -> SeedData {
        guard let url = bundle.url(forResource: "seed", withExtension: "json") else {
            throw SeedError.fileNotFound
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(SeedData.self, from: data)
    }

    enum SeedError: LocalizedError {
        case fileNotFound

        var errorDescription: String? {
            switch self {
            case .fileNotFound: "seed.json is missing from the app bundle."
            }
        }
    }
}
