import Foundation
import SwiftData

/// Imports the bundled exercise library + fixed weekly template on first launch.
///
/// Idempotent: it records the imported `seedVersion` on the WeeklySchedule and no-ops if the
/// store is already at or past that version. Exercises are matched by `seedID` rather than a
/// `.unique` constraint, since CloudKit doesn't support unique attributes.
enum SeedImporter {

    @MainActor
    static func importIfNeeded(context: ModelContext, bundle: Bundle = .main) {
        do {
            let seed = try SeedData.load(from: bundle)

            // Exercise programming is refreshed on EVERY launch, not gated on the version.
            //
            // Gating it was a trap: the version is recorded when the schedule is built, so a store
            // that had already seen v8 would skip the refresh forever — and a fix to a rep cycle or
            // a rest time would silently never reach a phone that had imported once. It's 32 rows;
            // just reconcile them.
            let exercisesBySeedID = try upsertExercises(seed, into: context)

            // The schedule, though, is only rebuilt on a version bump — it's expensive and it
            // cascades through routines.
            let schedules = try context.fetch(FetchDescriptor<WeeklySchedule>())
            if !schedules.contains(where: { $0.seedVersion >= seed.seedVersion }) {
                // A newer seed replaces the old schedule rather than sitting alongside it —
                // otherwise the store ends up with two "My Week"s. Past sessions keep their own
                // snapshot of the routine name and focus, so history is unaffected.
                for stale in schedules {
                    context.delete(stale)
                }
                try buildSchedule(seed, exercisesBySeedID: exercisesBySeedID, into: context)
                print("[SeedImporter] Rebuilt schedule for seed v\(seed.seedVersion).")
            }

            try context.save()
        } catch {
            // A failed seed shouldn't take the app down — it launches to an empty library instead.
            print("[SeedImporter] Import failed: \(error.localizedDescription)")
        }
    }

    /// Creates missing exercises and reconciles the ones already there. Identity and logged history
    /// are untouched — only the programming.
    @discardableResult
    private static func upsertExercises(_ seed: SeedData, into context: ModelContext) throws -> [String: Exercise] {
        let existingExercises = try context.fetch(FetchDescriptor<Exercise>())
        var bySeedID: [String: Exercise] = [:]
        for exercise in existingExercises {
            if let seedID = exercise.seedID { bySeedID[seedID] = exercise }
        }

        // Refresh what's already there. The importer used to ONLY create missing exercises, so a
        // seed bump silently never reached an existing library: new rest times, new alternatives,
        // and (worst) the v8 start-position and motion words would all sit unused on a phone that
        // had already imported v1. The exercise's identity and its logged history are untouched —
        // only the programming is updated.
        for item in seed.exercises {
            guard let existing = bySeedID[item.id] else { continue }
            existing.name = item.name
            existing.muscleGroup = item.muscleGroup
            existing.defaultRepRangeLow = item.repLow
            existing.defaultRepRangeHigh = item.repHigh
            existing.defaultTempo = Tempo(array: item.tempo)
            existing.formCues = item.formCues ?? []
            existing.demoURL = demoURL(for: item.demoQuery)
            existing.isUnilateral = item.isUnilateral
            existing.isIsolation = item.isIsolation
            existing.isTimed = item.isTimed ?? false
            existing.loadType = LoadType(rawValue: item.loadType) ?? .dumbbell
            existing.startsAtBottom = item.startPosition == "bottom"
            existing.concentricWord = item.concentricWord ?? "UP"
            existing.eccentricWord = item.eccentricWord ?? "DOWN"
            existing.startCue = item.startCue ?? ""
            existing.alternativeSeedIDs = item.alternatives ?? []
            existing.repResetSeconds = item.repResetSec ?? 1
            existing.sideSwitchSeconds = item.sideSwitchSec ?? 8
            existing.setupSeconds = item.setupSec ?? 45
            existing.restSeconds = item.restSec
                ?? (item.isIsolation ? seed.defaults.restSecondsIsolation : seed.defaults.restSecondsCompound)
            existing.updatedAt = Date()
        }

        for item in seed.exercises where bySeedID[item.id] == nil {
            let exercise = Exercise(
                seedID: item.id,
                name: item.name,
                muscleGroup: item.muscleGroup,
                defaultRepRangeLow: item.repLow,
                defaultRepRangeHigh: item.repHigh,
                defaultTempo: Tempo(array: item.tempo),
                demoURL: demoURL(for: item.demoQuery),
                formCues: item.formCues ?? [],
                isUnilateral: item.isUnilateral,
                isIsolation: item.isIsolation,
                isTimed: item.isTimed ?? false,
                isWarmupMove: item.isWarmupMove ?? false,
                loadType: LoadType(rawValue: item.loadType) ?? .dumbbell,
                startsAtBottom: item.startPosition == "bottom",
                concentricWord: item.concentricWord ?? "UP",
                eccentricWord: item.eccentricWord ?? "DOWN",
                startCue: item.startCue ?? "",
                alternativeSeedIDs: item.alternatives ?? [],
                repResetSeconds: item.repResetSec ?? 1,
                sideSwitchSeconds: item.sideSwitchSec ?? 8,
                setupSeconds: item.setupSec ?? 45,
                restSeconds: item.restSec
                    ?? (item.isIsolation ? seed.defaults.restSecondsIsolation : seed.defaults.restSecondsCompound)
            )
            context.insert(exercise)
            bySeedID[item.id] = exercise
        }

        return bySeedID
    }

    /// One DayTemplate per weekday, each owning a Full and an Express routine.
    private static func buildSchedule(
        _ seed: SeedData,
        exercisesBySeedID bySeedID: [String: Exercise],
        into context: ModelContext
    ) throws {
        let schedule = WeeklySchedule(name: "My Week", isActive: true, seedVersion: seed.seedVersion)
        context.insert(schedule)
        var days: [DayTemplate] = []

        for (index, seedDay) in seed.weeklyTemplate.days.enumerated() {
            guard let weekday = Weekday(seedName: seedDay.weekday) else { continue }

            let day = DayTemplate(
                weekday: weekday,
                focusLabel: seedDay.focusLabel,
                isBonus: seedDay.isBonus
            )
            context.insert(day)
            day.schedule = schedule

            day.routineFull = makeRoutine(
                items: seedDay.full,
                variant: .full,
                day: seedDay,
                order: index,
                exercisesBySeedID: bySeedID,
                defaults: seed.defaults,
                context: context
            )
            day.routineExpress = makeRoutine(
                items: seedDay.express,
                variant: .express,
                day: seedDay,
                order: index,
                exercisesBySeedID: bySeedID,
                defaults: seed.defaults,
                context: context
            )

            // Seed the weekday's default type from the program's shape — bonus flag, or an empty
            // routine meaning rest. The user can re-flag any of these later in Settings.
            day.dayTypeRaw = (seedDay.isBonus ? DayType.bonus
                              : (day.isRestDay ? .rest : .workout)).rawValue

            days.append(day)
        }

        schedule.days = days
    }

    private static func makeRoutine(
        items: [SeedData.SeedRoutineItem],
        variant: SessionVariant,
        day: SeedData.SeedDay,
        order: Int,
        exercisesBySeedID: [String: Exercise],
        defaults: SeedData.Defaults,
        context: ModelContext
    ) -> Routine {
        let routine = Routine(
            name: day.focusLabel,
            order: order,
            variant: variant
        )
        context.insert(routine)

        var planned: [RoutineExercise] = []
        for (itemIndex, item) in items.enumerated() {
            guard let exercise = exercisesBySeedID[item.exerciseId] else { continue }

            // The exercise's own rest is movement-specific (seed v3) and beats the isolation/compound
            // default. Rope intervals define work as rounds, not sets — treat each round as a set.
            let rest = exercise.restSeconds
            let sets = item.sets ?? item.rounds ?? 1

            let routineExercise = RoutineExercise(
                exercise: exercise,
                order: itemIndex,
                targetSets: sets,
                repRangeLow: item.repLow ?? exercise.defaultRepRangeLow,
                repRangeHigh: item.repHigh ?? exercise.defaultRepRangeHigh,
                tempo: exercise.defaultTempo,
                restSeconds: rest,
                supersetGroup: item.superset,
                workSeconds: item.workSec,
                rounds: item.rounds,
                restBetweenRoundsSeconds: item.restSec
            )
            context.insert(routineExercise)
            routineExercise.routine = routine
            planned.append(routineExercise)
        }

        routine.exercises = planned
        return routine
    }

    /// The seed ships a search phrase rather than a hard-coded video, so links can't rot.
    private static func demoURL(for query: String?) -> String? {
        guard let query, !query.isEmpty,
              let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
        else { return nil }
        return "https://www.youtube.com/results?search_query=\(encoded)"
    }
}
