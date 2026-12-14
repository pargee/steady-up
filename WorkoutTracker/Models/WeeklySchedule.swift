import Foundation
import SwiftData

/// The preloaded fixed split. One active schedule; seeded on first launch, user-editable later.
@Model
final class WeeklySchedule {
    var id: UUID = UUID()
    var name: String = "My Week"
    var isActive: Bool = true
    var seedVersion: Int = 0

    /// Where you are in each rotation. Not a weekday — a position in the ordered list of workouts,
    /// carried across weeks. A workout day serves the workout the pointer points at; completing it
    /// advances the pointer. Missing a day advances nothing, so nothing is ever skipped.
    var workoutRotationIndex: Int = 0
    var bonusRotationIndex: Int = 0

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \DayTemplate.schedule)
    var days: [DayTemplate]?

    init(name: String = "My Week", isActive: Bool = true, seedVersion: Int = 0) {
        self.id = UUID()
        self.name = name
        self.isActive = isActive
        self.seedVersion = seedVersion
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    /// Monday-first, the way the program reads.
    var orderedDays: [DayTemplate] {
        let order = Weekday.programOrder
        return (days ?? []).sorted {
            (order.firstIndex(of: $0.weekday) ?? 0) < (order.firstIndex(of: $1.weekday) ?? 0)
        }
    }

    func day(for weekday: Weekday) -> DayTemplate? {
        (days ?? []).first { $0.weekdayRaw == weekday.rawValue }
    }

    func dayTemplate(id: UUID) -> DayTemplate? {
        (days ?? []).first { $0.id == id }
    }

    // MARK: Rotations
    //
    // The workouts are two ordered rings — the core split and the bonus sessions — derived from the
    // routines that already exist, in program order. Which weekday you do them on is a separate
    // choice (`DayType`); the rings themselves don't care about the calendar.

    /// The core split, in order: Upper A → Lower A → Upper B → Lower B.
    var workoutRotation: [DayTemplate] {
        orderedDays.filter { !$0.isBonus && !$0.isRestDay }
    }

    /// The optional sessions, in order: Arms & Core → Conditioning & Core.
    var bonusRotation: [DayTemplate] {
        orderedDays.filter { $0.isBonus && !$0.isRestDay }
    }

    /// The workout the pointer is currently on. Nil only if the rotation is somehow empty.
    var recommendedWorkout: DayTemplate? {
        Self.entry(at: workoutRotationIndex, in: workoutRotation)
    }

    var recommendedBonus: DayTemplate? {
        Self.entry(at: bonusRotationIndex, in: bonusRotation)
    }

    /// What to serve on a given weekday, honouring its type: the next workout, the next bonus, or —
    /// on a rest day — nothing.
    func recommended(for weekday: Weekday) -> DayTemplate? {
        switch dayType(for: weekday) {
        case .workout: recommendedWorkout
        case .bonus: recommendedBonus
        case .rest: nil
        }
    }

    func dayType(for weekday: Weekday) -> DayType {
        day(for: weekday)?.dayType ?? .rest
    }

    /// Weekdays you've committed to training on — the ones a missed day is measured against.
    var workoutWeekdays: Set<Weekday> {
        Set(orderedDays.filter { $0.dayType == .workout }.map(\.weekday))
    }

    /// Advance the pointer, but only when the *recommended* workout was the one completed.
    ///
    /// A session snapshots its focus label, so we match on that. Finish the workout the rotation was
    /// pointing at → step to the next. Do anything else (a one-off pick from the list, or the same
    /// workout twice) → the pointer holds, so your place in the program is exactly where you left it.
    func advance(afterCompletedFocus focus: String) {
        if focus == recommendedWorkout?.focusLabel {
            workoutRotationIndex += 1
            updatedAt = Date()
        } else if focus == recommendedBonus?.focusLabel {
            bonusRotationIndex += 1
            updatedAt = Date()
        }
    }

    /// Index into a ring, wrapping. The stored index grows without bound (it's a count of completed
    /// workouts, in effect); the wrap happens here so the ring never runs off the end.
    private static func entry(at index: Int, in ring: [DayTemplate]) -> DayTemplate? {
        guard !ring.isEmpty else { return nil }
        return ring[((index % ring.count) + ring.count) % ring.count]
    }
}

/// One weekday's focus plus both length variants.
@Model
final class DayTemplate {
    var id: UUID = UUID()
    /// Matches `Calendar.component(.weekday)` — Sunday == 1.
    var weekdayRaw: Int = 2
    var focusLabel: String = ""
    /// Bonus days (Wed/Sat) are explicitly skippable. This marks the *routine's* rotation membership
    /// (core vs bonus) and is fixed program content — distinct from `dayType`, which is your editable
    /// choice about the weekday.
    var isBonus: Bool = false

    /// Your choice for this weekday: workout, bonus, or rest. Empty means "not set yet" — for an
    /// install that predates this field — in which case `dayType` derives it from the seed shape, so
    /// no migration is needed.
    var dayTypeRaw: String = ""

    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    // Cascade: a day owns its two routines, so replacing the schedule on a seed bump takes the
    // old routines with it instead of orphaning them. Sessions hold their own snapshot of the
    // routine name/focus, so history survives a routine being deleted.
    @Relationship(deleteRule: .cascade)
    var routineFull: Routine?

    @Relationship(deleteRule: .cascade)
    var routineExpress: Routine?

    var schedule: WeeklySchedule?

    init(weekday: Weekday = .monday, focusLabel: String = "", isBonus: Bool = false) {
        self.id = UUID()
        self.weekdayRaw = weekday.rawValue
        self.focusLabel = focusLabel
        self.isBonus = isBonus
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    var weekday: Weekday {
        get { Weekday(rawValue: weekdayRaw) ?? .monday }
        set { weekdayRaw = newValue.rawValue }
    }

    func routine(for variant: SessionVariant) -> Routine? {
        switch variant {
        case .full: routineFull
        case .express: routineExpress
        }
    }

    /// Sunday — nothing planned. Derived from the routine, and the fallback source for `dayType`.
    var isRestDay: Bool {
        (routineFull?.isEmpty ?? true) && (routineExpress?.isEmpty ?? true)
    }

    /// Your choice for this weekday. Falls back to the seeded shape when unset, so an older store —
    /// or a weekday that never had a type written — still reads sensibly.
    var dayType: DayType {
        get {
            if let stored = DayType(rawValue: dayTypeRaw) { return stored }
            return isRestDay ? .rest : (isBonus ? .bonus : .workout)
        }
        set {
            dayTypeRaw = newValue.rawValue
            updatedAt = Date()
        }
    }
}
