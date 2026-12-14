#if DEBUG
import Foundation
import SwiftData

/// Generates plausible training history so the charts and the progression engine can be *seen*
/// working, rather than assumed to. DEBUG-only, and only ever runs behind an explicit launch
/// argument — it can't fire in a real session.
///
///     xcrun simctl launch <device> com.pargee.WorkoutTracker -demoHistory 1
///
/// The history it writes is a real double-progression climb: reps up to the top of the range, two
/// clean sessions, then the weight goes up and the reps reset — so the top-set chart shows the
/// staircase it should.
@MainActor
enum DemoHistory {

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-demoHistory")
    }

    /// UI tests share one simulator store, so a suite that generates history would silently change
    /// what the *next* suite sees — a first-timer becomes a trained lifter and the recommendations
    /// change out from under it. Tests that need a clean slate ask for one explicitly.
    static var resetRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-resetHistory")
    }

    /// UI tests that exercise the *guided run* need a session with loads already dialled in —
    /// otherwise the (correct) zero-load guard refuses to start and they never reach the thing
    /// they're testing. Tests that want to verify the guard itself simply don't pass this.
    static var prefillLoadsRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-prefillLoads")
    }

    /// Puts a plausible working weight on any set that has none.
    static func prefillLoads(in session: WorkoutSession) {
        for set in session.setLogs ?? [] where !set.isCompleted {
            guard let exercise = set.exercise, !exercise.isTimed else { continue }
            switch exercise.loadType {
            case .dumbbell, .vestBodyweight:
                if set.weight <= 0 { set.weight = exercise.isIsolation ? 15 : 30 }
            case .band:
                if (set.loadValue ?? 0) <= 0 { set.loadValue = 2 }
            case .bodyweight:
                break
            }
        }
    }

    /// Wipes logged history. Leaves the seeded library and schedule alone.
    static func resetHistory(context: ModelContext) {
        for session in (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? [] {
            for set in session.setLogs ?? [] { context.delete(set) }
            session.setLogs = []
            context.delete(session)
        }
        for state in (try? context.fetch(FetchDescriptor<ProgressionState>())) ?? [] {
            context.delete(state)
        }
        try? context.save()
    }

    /// 10 weeks, not 6: a lift needs ~5 sessions to climb the rep range plus 2 to consolidate before
    /// the weight moves, so a shorter history shows a flat line and hides the staircase entirely.
    static func generate(context: ModelContext, weeks: Int = 10) {
        // Start from a clean slate every time the flag is passed. Skipping when history exists made
        // the flag non-deterministic: a re-run inherited the *previous* run's data and silently
        // ignored the new parameters.
        resetHistory(context: context)

        guard let schedule = try? context.fetch(FetchDescriptor<WeeklySchedule>()).first else { return }
        let calendar = Calendar.current

        // Per exercise: where the climb currently sits.
        var reps: [UUID: Int] = [:]
        var weight: [UUID: Double] = [:]
        var cleanAtTop: [UUID: Int] = [:]

        // Oldest first, so the progression reads forward.
        for week in stride(from: weeks - 1, through: 0, by: -1) {
            for weekday in [Weekday.monday, .tuesday, .thursday, .friday] {
                guard let day = schedule.day(for: weekday),
                      let routine = day.routineFull,
                      !routine.isEmpty,
                      let date = dateFor(weekday: weekday, weeksAgo: week, calendar: calendar)
                else { continue }

                let session = WorkoutSession(
                    routine: routine,
                    date: date,
                    routineName: routine.name,
                    focusLabel: day.focusLabel,
                    variant: .full
                )
                session.startTime = date
                session.endTime = calendar.date(byAdding: .minute, value: 47, to: date)
                context.insert(session)

                var logs: [SetLog] = []
                for planned in routine.orderedExercises {
                    guard let exercise = planned.exercise, !exercise.isTimed else { continue }
                    let id = exercise.id

                    // Seed a starting load the first time we meet an exercise.
                    if weight[id] == nil {
                        weight[id] = startingWeight(for: exercise)
                        reps[id] = planned.repRangeLow
                        cleanAtTop[id] = 0
                    }

                    let currentReps = reps[id] ?? planned.repRangeLow
                    let currentWeight = weight[id] ?? 0

                    for index in 1...max(planned.targetSets, 1) {
                        let log = SetLog(
                            session: session,
                            exercise: exercise,
                            setIndex: index,
                            weight: currentWeight,
                            loadValue: exercise.loadType == .band ? 2 : nil,
                            reps: currentReps,
                            tempoActual: planned.tempo,
                            tempoHeld: true,
                            difficulty: currentReps >= planned.repRangeHigh ? .moderate : .easy,
                            isAccessory: planned.isAccessory
                        )
                        log.completedAt = calendar.date(byAdding: .minute, value: index * 2, to: date)
                        context.insert(log)
                        log.session = session
                        logs.append(log)
                    }

                    // Advance the climb exactly the way the engine would.
                    if currentReps >= planned.repRangeHigh {
                        cleanAtTop[id] = (cleanAtTop[id] ?? 0) + 1
                        if (cleanAtTop[id] ?? 0) >= 2 {
                            weight[id] = currentWeight + max(exercise.loadType.increment, 0)
                            reps[id] = planned.repRangeLow
                            cleanAtTop[id] = 0
                        }
                    } else {
                        reps[id] = currentReps + 1
                    }
                }

                session.setLogs = logs
            }
        }

        try? context.save()

        // Bring ProgressionState in line with the history we just invented.
        for session in (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? [] where session.isComplete {
            ProgressionService.refreshStates(after: session, context: context)
        }

        print("[DemoHistory] Generated \(weeks) weeks of training history.")
    }

    private static func dateFor(weekday: Weekday, weeksAgo: Int, calendar: Calendar) -> Date? {
        guard let weekStart = calendar.dateInterval(of: .weekOfYear, for: Date())?.start,
              let target = calendar.date(byAdding: .weekOfYear, value: -weeksAgo, to: weekStart)
        else { return nil }

        // Calendar weekday is 1-based from Sunday; our program week starts Monday.
        let offset = (weekday.rawValue - calendar.firstWeekday + 7) % 7
        let date = calendar.date(byAdding: .day, value: offset, to: target)
        // Never invent sessions in the future.
        return date.map { min($0, Date()) }
    }

    /// A plausible working weight, so the charts don't all start at zero.
    private static func startingWeight(for exercise: Exercise) -> Double {
        switch exercise.loadType {
        case .bodyweight: 0
        case .band: 0
        case .dumbbell, .vestBodyweight:
            switch exercise.muscleGroup {
            case "chest", "back", "chest_upper", "shoulders": 30
            case "quads", "hamstrings", "glutes": 35
            case "calves", "core": 25
            default: exercise.isIsolation ? 15 : 25
            }
        }
    }
}
#endif
