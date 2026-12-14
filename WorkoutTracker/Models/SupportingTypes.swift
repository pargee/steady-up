import Foundation

/// Prescribed rep cadence, in seconds: 4/0/2/0 = 4s down, no bottom hold, 2s up, no top hold.
/// The 20/20 finisher is 20/0/20/0.
struct Tempo: Codable, Hashable, Sendable {
    var eccentric: Int
    var bottomPause: Int
    var concentric: Int
    var topPause: Int

    init(eccentric: Int = 4, bottomPause: Int = 0, concentric: Int = 2, topPause: Int = 0) {
        self.eccentric = eccentric
        self.bottomPause = bottomPause
        self.concentric = concentric
        self.topPause = topPause
    }

    /// Builds from the seed JSON's `[e, bp, c, tp]` form. Missing entries fall back to 0.
    init(array: [Int]) {
        self.init(
            eccentric: array.count > 0 ? array[0] : 0,
            bottomPause: array.count > 1 ? array[1] : 0,
            concentric: array.count > 2 ? array[2] : 0,
            topPause: array.count > 3 ? array[3] : 0
        )
    }

    static let standard = Tempo(eccentric: 4, bottomPause: 0, concentric: 2, topPause: 0)
    static let none = Tempo(eccentric: 0, bottomPause: 0, concentric: 0, topPause: 0)

    var isUnspecified: Bool { secondsPerRep == 0 }
    var secondsPerRep: Int { eccentric + bottomPause + concentric + topPause }
    var display: String { "\(eccentric)/\(bottomPause)/\(concentric)/\(topPause)" }
    var asArray: [Int] { [eccentric, bottomPause, concentric, topPause] }
}

/// Per-set effort rating: how close to failure you were. Deliberately NOT a measure of form —
/// that's `SetLog.tempoHeld`, and the two are orthogonal. A set can be hard *and* clean (which is
/// the set that earns you the weight), or easy *and* rushed (which shouldn't count at all).
///
/// The raw values are stable — only the copy is friendly. Renaming the cases would silently
/// invalidate every logged set and every exported file.
enum Difficulty: String, Codable, CaseIterable, Sendable {
    case easy, moderate, hard

    /// How it reads on the button, phrased as the question you actually ask yourself.
    var label: String {
        switch self {
        case .easy: "Too easy"
        case .moderate: "Just right"
        case .hard: "Too hard"
        }
    }

    /// The reps-in-reserve anchor that makes the rating mean the same thing every time
    /// (PROJECT-PLAN §4). Without it, "hard" drifts with your mood.
    var anchor: String {
        switch self {
        case .easy: "3+ reps left in the tank"
        case .moderate: "1–2 reps left — where you want to be"
        case .hard: "0–1 left, nothing in reserve"
        }
    }
}

/// What the progression engine adds when it's time to add load.
enum LoadType: String, Codable, CaseIterable, Sendable {
    case dumbbell, band, vestBodyweight, bodyweight

    var label: String {
        switch self {
        case .dumbbell: "Dumbbell"
        case .band: "Band"
        case .vestBodyweight: "Vest"
        case .bodyweight: "Bodyweight"
        }
    }

    /// Bodyweight moves have no load field worth showing.
    var tracksWeight: Bool { self != .bodyweight }

    /// Unit shown next to the load stepper.
    var loadUnit: String {
        switch self {
        case .dumbbell, .vestBodyweight: "lb"
        case .band: "level"
        case .bodyweight: ""
        }
    }

    /// The step the load stepper moves by. Bands step one level at a time.
    var increment: Double {
        switch self {
        case .dumbbell, .vestBodyweight: 5
        case .band: 1
        case .bodyweight: 0
        }
    }
}

/// The two length variants every day ships with.
enum SessionVariant: String, Codable, CaseIterable, Sendable {
    case full, express

    var label: String {
        switch self {
        case .full: "Full"
        case .express: "Express"
        }
    }

    /// Fallback only, for when there's no routine to measure. Deliberately NOT a duration: the
    /// nominal "~30 min" was a lie — a Full day at this tempo is 47–64 minutes, and the app said
    /// 30 anywhere it hadn't been handed a routine to compute from.
    var subtitle: String {
        switch self {
        case .full: "Everything"
        case .express: "Trimmed"
        }
    }
}

extension String {
    /// "horizontal push/pull" → "Horizontal push/pull". Sentence case, without touching the rest of
    /// the string (`.capitalized` would give "Horizontal Push/Pull").
    var sentenceCased: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}

enum CardioType: String, Codable, CaseIterable, Sendable {
    case run, jumpRope, walk, cycle, other
}

enum CardioSource: String, Codable, CaseIterable, Sendable {
    case healthKit, manual
}

/// Weekday, matching `Calendar.component(.weekday)` (Sunday == 1).
enum Weekday: Int, Codable, CaseIterable, Identifiable, Sendable {
    case sunday = 1, monday, tuesday, wednesday, thursday, friday, saturday

    var id: Int { rawValue }

    /// Parses the seed JSON's lowercase weekday names.
    init?(seedName: String) {
        switch seedName.lowercased() {
        case "sunday": self = .sunday
        case "monday": self = .monday
        case "tuesday": self = .tuesday
        case "wednesday": self = .wednesday
        case "thursday": self = .thursday
        case "friday": self = .friday
        case "saturday": self = .saturday
        default: return nil
        }
    }

    static var today: Weekday {
        Weekday(rawValue: Calendar.current.component(.weekday, from: Date())) ?? .monday
    }

    var shortName: String {
        switch self {
        case .sunday: "Sun"
        case .monday: "Mon"
        case .tuesday: "Tue"
        case .wednesday: "Wed"
        case .thursday: "Thu"
        case .friday: "Fri"
        case .saturday: "Sat"
        }
    }

    var fullName: String {
        switch self {
        case .sunday: "Sunday"
        case .monday: "Monday"
        case .tuesday: "Tuesday"
        case .wednesday: "Wednesday"
        case .thursday: "Thursday"
        case .friday: "Friday"
        case .saturday: "Saturday"
        }
    }

    /// Week order for pickers: the program's week starts Monday and ends Sunday.
    static var programOrder: [Weekday] {
        [.monday, .tuesday, .wednesday, .thursday, .friday, .saturday, .sunday]
    }
}

/// What a weekday is *for*. This is the user's choice about their week's shape — separate from which
/// workout the rotation happens to serve on that day. A workout day you skip is a miss; a bonus day
/// you skip is not; a rest day expects nothing.
enum DayType: String, Codable, CaseIterable, Sendable {
    case workout
    case bonus
    case rest

    var label: String {
        switch self {
        case .workout: "Workout"
        case .bonus: "Bonus"
        case .rest: "Rest"
        }
    }

    var glyph: String {
        switch self {
        case .workout: "figure.strengthtraining.traditional"
        case .bonus: "sparkles"
        case .rest: "moon.zzz.fill"
        }
    }
}

extension String {
    /// A focus label ("Upper A — horizontal push/pull") with its descriptive tail sentence-cased,
    /// leaving the "Upper A" part alone.
    var sentenceCasedFocus: String {
        let parts = components(separatedBy: " — ")
        guard parts.count > 1 else { return self }
        return ([parts[0]] + parts.dropFirst().map(\.sentenceCased)).joined(separator: " — ")
    }
}
