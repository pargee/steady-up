import Foundation
import Observation
import SwiftData
import UIKit

/// Drives the whole workout hands-free: counts every rep at tempo, switches you left→right,
/// rests you between sets, and walks you into the next exercise.
///
/// The routine is flattened up front into an ordered queue of `Segment`s — sets and the gaps
/// between them. Supersets, rests and transitions then fall out of the sequence rather than being
/// special-cased at runtime.
///
/// Two kinds of time, and the distinction is the whole design:
/// - **Inside a set** you never touch the screen. Tempo holds, rep resets and side switches live here.
/// - **In a gap** you recover and you log. Every gap shows the same thing: countdown, log card for
///   the set you just finished, and a preview of what's next.
@MainActor
@Observable
final class GuidedSession {

    // MARK: Plan

    enum GapKind: Equatable {
        case setRest          // between sets of the same exercise, or after a superset round
        case supersetSwap     // A1 -> A2: swap dumbbells, don't rest
        case transition       // moving to a new exercise; auto-starts with a warning
    }

    enum Segment {
        /// A working set. `setLogID` ties it back to the pending SetLog it will write into.
        case set(setLogID: UUID)
        case gap(kind: GapKind, seconds: Int)
    }

    /// What the user is doing right now.
    enum Phase: Equatable {
        case idle
        case countIn(remaining: Int)
        case rep(index: Int, total: Int, side: Side?, motion: Motion, remaining: Int)
        case repReset(remaining: Int)
        case sideSwitch(remaining: Int)
        case timedWork(remaining: Int)
        case gap(kind: GapKind, remaining: Int)
        case finished
    }

    enum Side: String, Equatable {
        case left = "LEFT", right = "RIGHT"
    }

    /// The four tempo phases, plus the unloaded reset which is deliberately not one of them.
    enum Motion: String, Equatable {
        case down = "DOWN", bottomHold = "HOLD", up = "UP", topHold = "SQUEEZE"
    }

    // MARK: State

    private(set) var phase: Phase = .idle
    /// How long the current phase started out as — the ring drains against this.
    private(set) var phaseTotal: Int = 1
    private(set) var isPaused = false
    /// The set currently being performed, or — during a gap — the one just finished, so the log
    /// card has something to bind to.
    private(set) var activeSetLogID: UUID?
    private(set) var justFinishedSetLogID: UUID?
    /// Reps the timer actually counted, so a set cut short logs what really happened.
    private(set) var completedReps = 0

    /// The flattened plan. Exposed read-only so the sequencing (supersets, rests, transitions)
    /// can be unit-tested without driving the UI.
    private(set) var segments: [Segment] = []
    private var index = 0
    private var ticker: Timer?
    private var subTicksRemaining = 0

    private let context: ModelContext
    private let session: WorkoutSession
    private let countInSeconds = 3
    private let getReadyWarning = 10

    /// Even a `4/0/2/0` gets a beat in the stretch. A zero in the tempo means "don't *hold* it",
    /// not "reverse instantly" — snapping straight from eccentric to concentric is jarring and
    /// it's where you bounce out of the bottom. Still under load, so it costs no tension.
    static let minimumTurnaroundSeconds = 1

    /// Called when a set finishes so the view can auto-log it.
    var onSetCompleted: ((UUID, Int) -> Void)?
    /// Called when a set is skipped outright — it should be removed, not logged.
    var onSetSkipped: ((UUID) -> Void)?

    /// Fires on every Live Activity push. Exists so tests can prove the ENGINE drives the island —
    /// the whole point is that it keeps working with the app backgrounded and the screen off.
    var onActivityPush: ((String) -> Void)?

    /// The last key we pushed, so we only push on a real transition.
    private var lastActivityKey: String?

    init(session: WorkoutSession, context: ModelContext) {
        self.session = session
        self.context = context
        segments = Self.plan(for: session)
    }

    // MARK: Plan construction

    /// Groups consecutive planned exercises by superset label, then lays out
    /// round-by-round: A1 → swap → A2 → rest → A1 → swap → A2 → rest …
    ///
    /// Straight (non-superset) exercises are just a group of one: set → rest → set → rest …
    ///
    /// Static so the duration estimate is computed from the *same* plan the engine will run —
    /// two implementations of this would drift and the countdown would start lying.
    /// One slot in the day: the sets that share a `plannedOrder`.
    struct Slot {
        var order: Int
        var supersetGroup: String?
        var exercise: Exercise
        /// Sets in this slot, by set index.
        var sets: [SetLog]
    }

    /// The day, as it actually stands — built from the *sets*, not from the routine.
    ///
    /// This is what makes swapping and skipping work. Rebuilding the plan from `routine.exercises`
    /// would silently drop a swapped-in exercise (it matches no RoutineExercise) and would happily
    /// re-add one you'd skipped. The sets are the truth; the routine is only where they came from.
    static func slots(for session: WorkoutSession) -> [Slot] {
        let logs = (session.setLogs ?? []).filter { !$0.isDeleted && $0.exercise != nil }
        let grouped = Dictionary(grouping: logs, by: \.plannedOrder)

        return grouped.keys.sorted().compactMap { order in
            let sets = (grouped[order] ?? []).sorted { $0.setIndex < $1.setIndex }
            guard let exercise = sets.first?.exercise else { return nil }
            return Slot(
                order: order,
                supersetGroup: sets.first?.supersetGroup,
                exercise: exercise,
                sets: sets
            )
        }
    }

    /// Consecutive slots sharing a superset label form one group. A straight exercise is a group of one.
    static func supersetGroups(in slots: [Slot]) -> [[Slot]] {
        var groups: [[Slot]] = []
        for slot in slots {
            if let label = slot.supersetGroup,
               let last = groups.last,
               last.first?.supersetGroup == label {
                groups[groups.count - 1].append(slot)
            } else {
                groups.append([slot])
            }
        }
        return groups
    }

    static func plan(for session: WorkoutSession) -> [Segment] {
        let groups = supersetGroups(in: slots(for: session))
        guard !groups.isEmpty else { return [] }

        var result: [Segment] = []
        for (groupIndex, group) in groups.enumerated() {
            let rounds = group.map(\.sets.count).max() ?? 1

            for round in 1...max(rounds, 1) {
                for (memberIndex, member) in group.enumerated() {
                    // A member with fewer sets than the round count drops out of later rounds.
                    guard round <= member.sets.count else { continue }
                    result.append(.set(setLogID: member.sets[round - 1].id))

                    let isLastOfRound = memberIndex == group.count - 1
                    if !isLastOfRound {
                        // Inside a superset: swap equipment, don't rest.
                        result.append(.gap(kind: .supersetSwap, seconds: 20))
                    }
                }

                let isLastRound = round == rounds
                if !isLastRound {
                    // Rest after the whole round — this is what makes a superset a superset.
                    let rest = group.map(\.exercise.restSeconds).max() ?? 60
                    result.append(.gap(kind: .setRest, seconds: rest))
                }
            }

            // Walk into the next exercise, paced by how long that one takes to set up.
            if groupIndex < groups.count - 1, let next = groups[groupIndex + 1].first?.exercise {
                result.append(.gap(kind: .transition, seconds: next.setupSeconds))
            }
        }

        return result
    }

    /// How long a single set takes: count-in, every rep at its tempo, the resets between them,
    /// and — for unilateral work — both sides plus the switch.
    static func workSeconds(for log: SetLog) -> Int {
        guard let exercise = log.exercise else { return 0 }
        let sides = exercise.isUnilateral ? 2 : 1

        let perSide: Int
        if exercise.isTimed {
            perSide = log.durationSeconds ?? 30
        } else {
            let tempo = log.tempoActual ?? exercise.defaultTempo
            // Mirror the engine's clamps, including the minimum turnaround in the stretch.
            let perRep = max(tempo.eccentric, 1)
                + max(tempo.bottomPause, minimumTurnaroundSeconds)
                + max(tempo.concentric, 1)
                + tempo.topPause
            let reps = max(log.reps, 1)
            perSide = reps * perRep + max(reps - 1, 0) * exercise.repResetSeconds
        }

        let switchTime = exercise.isUnilateral ? exercise.sideSwitchSeconds : 0
        return 3 /* count-in */ + perSide * sides + switchTime
    }

    /// Estimated length of the whole session — the sum of every rep, rest, swap and transition.
    /// This is what the countdown counts down from, so it's a real number, not "about 30 minutes".
    static func estimatedSeconds(for session: WorkoutSession) -> Int {
        let logs = session.setLogs ?? []
        return plan(for: session).reduce(0) { total, segment in
            switch segment {
            case .gap(_, let seconds):
                return total + seconds
            case .set(let id):
                guard let log = logs.first(where: { $0.id == id }) else { return total }
                return total + workSeconds(for: log)
            }
        }
    }

    /// Estimated length of a routine before a session exists — what Today shows on the toggle.
    ///
    /// `atTopOfRange` matters more than it looks: sets prefill at the *bottom* of the rep range, so
    /// the bottom estimate is what a fresh session costs — but double progression means you spend
    /// most of your life climbing toward the top, where every set is ~50% longer. Showing only the
    /// bottom number would quietly under-promise by ten minutes.
    static func estimatedSeconds(for routine: Routine, atTopOfRange: Bool = false) -> Int {
        let planned = routine.orderedExercises
        guard !planned.isEmpty else { return 0 }

        // The routine hasn't become sets yet, so this groups the *plan*. Once a session exists,
        // `slots(for:)` takes over — and it reflects any swaps or skips.
        var groups: [[RoutineExercise]] = []
        for item in planned {
            if let label = item.supersetGroup,
               let last = groups.last,
               last.first?.supersetGroup == label {
                groups[groups.count - 1].append(item)
            } else {
                groups.append([item])
            }
        }

        var total = 0
        for (groupIndex, group) in groups.enumerated() {
            let rounds = group.map(\.targetSets).max() ?? 1

            for round in 1...max(rounds, 1) {
                for (memberIndex, member) in group.enumerated() {
                    guard round <= member.targetSets, let exercise = member.exercise else { continue }
                    total += plannedWorkSeconds(for: member, exercise: exercise, atTopOfRange: atTopOfRange)
                    if memberIndex != group.count - 1 { total += 20 }   // superset swap
                }
                if round != rounds {
                    total += group.compactMap { $0.exercise?.restSeconds }.max() ?? 60
                }
            }

            if groupIndex < groups.count - 1, let next = groups[groupIndex + 1].first?.exercise {
                total += next.setupSeconds
            }
        }
        return total
    }

    /// Same arithmetic as `workSeconds(for:)`, but from the plan rather than a logged set.
    private static func plannedWorkSeconds(
        for planned: RoutineExercise,
        exercise: Exercise,
        atTopOfRange: Bool
    ) -> Int {
        let sides = exercise.isUnilateral ? 2 : 1

        let perSide: Int
        if exercise.isTimed {
            perSide = planned.workSeconds ?? 30
        } else {
            let tempo = planned.tempo
            let perRep = max(tempo.eccentric, 1)
                + max(tempo.bottomPause, minimumTurnaroundSeconds)
                + max(tempo.concentric, 1)
                + tempo.topPause
            let reps = max(atTopOfRange ? planned.repRangeHigh : planned.repRangeLow, 1)
            perSide = reps * perRep + max(reps - 1, 0) * exercise.repResetSeconds
        }

        let switchTime = exercise.isUnilateral ? exercise.sideSwitchSeconds : 0
        return 3 + perSide * sides + switchTime
    }

    // MARK: Lookups

    func setLog(_ id: UUID?) -> SetLog? {
        guard let id else { return nil }
        return (session.setLogs ?? []).first { $0.id == id }
    }

    /// What the set was *aiming* for. Captured when the set finishes, because logging immediately
    /// overwrites `log.reps` with what you actually got — after which the target is gone.
    private(set) var justFinishedTargetReps: Int?

    /// The exercise coming up after the current position — drives the "next up" card.
    var nextExercise: Exercise? {
        for segment in segments[min(index, segments.count)...] {
            if case .set(let id) = segment { return setLog(id)?.exercise }
        }
        return nil
    }

    var nextSetLog: SetLog? {
        for segment in segments[min(index, segments.count)...] {
            if case .set(let id) = segment { return setLog(id) }
        }
        return nil
    }

    var isFinished: Bool { phase == .finished }

    /// What to call this half of the rep, on THIS movement. "UP" is simply wrong for a lat
    /// pulldown, where the concentric goes down.
    func word(for motion: Motion) -> String {
        guard let exercise = currentExercise else { return motion.rawValue }
        switch motion {
        case .up: return exercise.concentricWord
        case .down: return exercise.eccentricWord
        case .bottomHold, .topHold: return "HOLD"
        }
    }

    /// Where to be when the count-in ends.
    var startCue: String? {
        let cue = currentExercise?.startCue ?? ""
        return cue.isEmpty ? nil : cue
    }

    // MARK: Live Activity feed

    /// One push per SET, one per gap, one per side switch, one per pause. Nothing else.
    ///
    /// The budget is the whole design constraint here, and it took two goes to get right:
    ///   - per-MOTION (DOWN → HOLD → UP → RESET): ~1,300 pushes a session. Throttled. Island freezes.
    ///   - per-REP: ~350 a session. Works, but buys a rep counter nobody needs on a lock screen.
    ///   - per-SET (this): ~45 a session, and nothing is lost.
    ///
    /// Nothing is lost because the countdown is a *deadline* the widget ticks locally, so the clock
    /// keeps running between pushes for free — and you're hearing every rep anyway. What you can't
    /// hear is which set you're on and how long until it's done, and that only changes once a set.
    var activityKey: String {
        let base: String = switch phase {
        case .idle: "idle"
        case .finished: "finished"
        // The whole set — count-in, every rep, every reset — is ONE state.
        case .countIn, .rep, .repReset:
            "set-\(activeSetLogID?.uuidString ?? "")-\(currentSide?.rawValue ?? "")"
        // A side switch is worth a push: it's a different instruction and a new deadline.
        case .sideSwitch: "switch-\(activeSetLogID?.uuidString ?? "")"
        case .timedWork: "timed-\(activeSetLogID?.uuidString ?? "")-\(currentSide?.rawValue ?? "")"
        // The cooldown: rest, superset swap, walking to the next exercise.
        // phaseTotal is in the key on purpose: "+30s" extends the gap, which changes the DEADLINE.
        // Without it the key was identical, nothing was pushed, and the island kept counting down
        // to the old deadline — the timer on your phone and the timer on your lock screen disagreed.
        case .gap(let kind, _): "gap-\(kind)-\(completedSetCount)-\(phaseTotal)"
        }
        return base + (isPaused ? "-paused" : "")
    }

    /// Six characters or so, for the collapsed island.
    private var compactWord: String {
        switch phase {
        case .idle: "READY"
        case .finished: "DONE"
        case .countIn, .rep, .repReset:
            setPosition.map { "SET \($0.index)" } ?? "WORK"
        case .sideSwitch: "SWITCH"
        case .timedWork: "WORK"
        case .gap(let kind, _):
            switch kind {
            case .setRest: "REST"
            case .supersetSwap: "SWAP"
            case .transition: "NEXT"
            }
        }
    }

    /// "Set 2 of 3" — which set of the current exercise you're on.
    private var setPosition: (index: Int, total: Int)? {
        guard let log = setLog(activeSetLogID), let exercise = log.exercise else { return nil }
        let total = (session.setLogs ?? [])
            .filter { $0.exercise?.id == exercise.id && $0.plannedOrder == log.plannedOrder }
            .count
        return (log.setIndex, max(total, log.setIndex))
    }

    /// Seconds left in whatever's happening right now.
    private var phaseRemaining: Int {
        switch phase {
        case .countIn(let r), .repReset(let r), .sideSwitch(let r), .timedWork(let r), .gap(_, let r):
            r
        case .rep(_, _, _, _, let r):
            r
        case .idle, .finished:
            0
        }
    }

    private var phaseWord: String {
        switch phase {
        case .idle: "READY"
        case .finished: "DONE"
        case .countIn: "READY"
        // Coarse on purpose: the beeps cue DOWN/UP. Pushing those would cost four updates a rep.
        case .rep, .repReset: "WORK"
        case .sideSwitch: "SWITCH"
        case .timedWork: "WORK"
        case .gap(let kind, _):
            switch kind {
            case .setRest: "REST"
            case .supersetSwap: "SWAP"
            case .transition: "NEXT"
            }
        }
    }

    private var phaseDetail: String {
        switch phase {
        // Deliberately NOT the rep count: with one push per set it would sit there stale. The set
        // position is true for the whole set, and the countdown tells you the rest.
        case .countIn, .rep, .repReset:
            let sideText = currentSide.map { "\($0.rawValue) · " } ?? ""
            if let position = setPosition {
                return "\(sideText)Set \(position.index) of \(position.total)"
            }
            return sideText.isEmpty ? "Working" : String(sideText.dropLast(3))
        case .sideSwitch:
            return "Now the right"
        case .timedWork:
            return currentSide.map { "\($0.rawValue) side" } ?? "Hold"
        case .gap(let kind, _):
            let next = nextExercise?.name
            switch kind {
            case .setRest: return next.map { "Next: \($0)" } ?? "Rest"
            case .supersetSwap: return next.map { "Straight into \($0)" } ?? "Swap"
            case .transition: return next.map { "Next: \($0)" } ?? "Next up"
            }
        case .finished:
            return "Every set logged"
        case .idle:
            return ""
        }
    }

    #if canImport(ActivityKit)
    /// A snapshot for the Lock Screen / island. The countdown goes out as a *deadline* so the
    /// widget can tick it locally without us pushing every second.
    func activityState() -> WorkoutActivityAttributes.ContentState {
        // While working, count down to the end of the SET — not the end of the current 4-second
        // motion. A motion-level deadline would need a push per motion, which is the budget trap.
        let remaining: Int = switch phase {
        case .gap(_, let r): r
        case .idle, .finished: 0
        default: remainingInCurrentSegment
        }
        return WorkoutActivityAttributes.ContentState(
            exercise: setLog(activeSetLogID)?.exercise?.name ?? nextExercise?.name ?? "",
            phase: phaseWord,
            detail: phaseDetail,
            compactLabel: compactWord,
            phaseEndsAt: (isPaused || remaining <= 0) ? nil : Date().addingTimeInterval(TimeInterval(remaining)),
            isPaused: isPaused,
            pausedSecondsRemaining: remaining,
            completedSets: completedSetCount,
            totalSets: totalSets,
            sessionSecondsRemaining: remainingSeconds,
            isFinished: isFinished
        )
    }
    #endif

    // MARK: Time remaining

    /// Seconds of work left: what's left of the set you're in, plus everything still queued.
    ///
    /// Deliberately NOT `estimate − wall-clock elapsed`. That version drained while you were
    /// paused, drained while you were setting up the bench, and had no idea whether you'd done one
    /// set or twenty. This one only moves when you do — so pausing pauses it, and a long rest costs
    /// exactly the rest, not the rest plus your dithering.
    var remainingSeconds: Int {
        var total = remainingInCurrentSegment

        let next = min(index + 1, segments.count)
        for segment in segments[next...] {
            switch segment {
            case .gap(_, let seconds):
                total += seconds
            case .set(let id):
                guard let log = setLog(id), !log.isCompleted else { continue }
                total += Self.workSeconds(for: log)
            }
        }
        return total
    }

    /// What's left of the thing happening right now — including the reps still to come in this set.
    var remainingInCurrentSegment: Int {
        if case .gap(_, let remaining) = phase { return remaining }
        guard let log = setLog(activeSetLogID), let exercise = log.exercise else { return 0 }

        if exercise.isTimed {
            var total = 0
            if case .timedWork(let remaining) = phase { total += remaining }
            if case .sideSwitch(let remaining) = phase { total += remaining }
            // Still on the left of a two-sided hold: the switch and the whole other side are to come.
            if exercise.isUnilateral, currentSide == .left {
                total += exercise.sideSwitchSeconds + (log.durationSeconds ?? 30)
            }
            return total
        }

        let tempo = log.tempoActual ?? exercise.defaultTempo
        let perRep = max(tempo.eccentric, 1)
            + max(tempo.bottomPause, Self.minimumTurnaroundSeconds)
            + max(tempo.concentric, 1)
            + tempo.topPause
            + exercise.repResetSeconds

        var total = 0
        var onSideSwitch = false

        switch phase {
        case .countIn(let remaining):
            total += remaining + targetReps * perRep
        case .rep(let repIndex, _, _, _, let remaining):
            // This phase, plus the reps after this one on this side.
            total += remaining + max(targetReps - repIndex, 0) * perRep
        case .repReset(let remaining):
            total += remaining + max(targetReps - completedReps, 0) * perRep
        case .sideSwitch(let remaining):
            onSideSwitch = true
            total += remaining + targetReps * perRep   // the whole right side is still to come
        default:
            break
        }

        // Unilateral, still on the left, and not already counting the switch above: the swap and
        // the entire second side are still ahead of us.
        if exercise.isUnilateral, currentSide == .left, !onSideSwitch {
            total += exercise.sideSwitchSeconds + targetReps * perRep
        }

        return total
    }

    /// Work left in a session that hasn't been driven by the guide — the manual logging screen.
    /// Same idea: sum what's *undone*, don't subtract a stopwatch.
    static func remainingSeconds(for session: WorkoutSession) -> Int {
        let logs = session.setLogs ?? []
        let plan = plan(for: session)

        // Skip the rests that sit before the first set you still owe — you don't have to serve a
        // rest for a set you already did.
        guard let firstPending = plan.firstIndex(where: { segment in
            if case .set(let id) = segment, let log = logs.first(where: { $0.id == id }) {
                return !log.isCompleted
            }
            return false
        }) else { return 0 }

        return plan[firstPending...].reduce(0) { total, segment in
            switch segment {
            case .gap(_, let seconds):
                return total + seconds
            case .set(let id):
                guard let log = logs.first(where: { $0.id == id }), !log.isCompleted else { return total }
                return total + workSeconds(for: log)
            }
        }
    }

    var totalSets: Int {
        segments.reduce(0) { count, segment in
            if case .set = segment { return count + 1 }
            return count
        }
    }

    var completedSetCount: Int {
        segments[..<min(index, segments.count)].reduce(0) { count, segment in
            if case .set = segment { return count + 1 }
            return count
        }
    }

    // MARK: Control

    func start() {
        guard !segments.isEmpty else {
            phase = .finished
            return
        }
        ToneEngine.shared.activate()
        // Keep the screen alive; the audio session covers the locked case.
        UIApplication.shared.isIdleTimerDisabled = true
        index = resumeIndex
        beginSegment()
        startTicking()

        #if canImport(ActivityKit)
        LiveActivityController.shared.start(focusLabel: session.focusLabel, state: activityState())
        lastActivityKey = activityKey
        onActivityPush?(activityKey)
        #endif
    }

    /// Where to pick up. Starting at 0 every time meant that relaunching mid-workout — a crash, a
    /// phone reboot — dropped you back at the top of the plan and re-ran sets you'd already logged.
    /// Resume at the first set you still owe, and skip the rest that would have preceded it.
    private var resumeIndex: Int {
        let firstPending = segments.firstIndex { segment in
            guard case .set(let id) = segment else { return false }
            return setLog(id)?.isCompleted == false
        }
        // Everything logged already: nothing left to drive.
        return firstPending ?? segments.count
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        ToneEngine.shared.deactivate()
        UIApplication.shared.isIdleTimerDisabled = false

        #if canImport(ActivityKit)
        LiveActivityController.shared.end(activityState())
        lastActivityKey = nil
        #endif
    }

    /// Push the island IF the state actually changed. Called from the tick loop and from every
    /// control, so it fires whether or not any view is on screen.
    private func syncActivity() {
        let key = activityKey
        guard key != lastActivityKey else { return }
        lastActivityKey = key
        onActivityPush?(key)

        #if canImport(ActivityKit)
        LiveActivityController.shared.update(activityState())
        #endif
    }

    /// Pause works in every phase — mid-rep, mid-switch, mid-rest.
    func togglePause() {
        isPaused.toggle()
        Haptics.tick()
        if !isPaused, case .rep = phase {
            ToneEngine.shared.play(.start)
        }
        syncActivity()
    }

    /// "I'm ready" — skip the rest of a gap.
    func skipGap() {
        guard case .gap = phase else { return }
        advance()
        syncActivity()
    }

    /// Need longer.
    func extendGap(by seconds: Int) {
        guard case .gap(let kind, let remaining) = phase else { return }
        let extended = remaining + seconds
        // Re-baseline the ring, otherwise it would sit past full.
        phaseTotal = max(phaseTotal, extended)
        phase = .gap(kind: kind, remaining: extended)
        Haptics.tick()
        syncActivity()
    }

    /// Ends the current set early — you couldn't get the last reps. Logs what you actually did.
    func endSetEarly() {
        guard isInSet else { return }
        // Cut off whatever cue was mid-flight, or you hear the interrupted rep tone and the
        // set-complete tone one after the other.
        ToneEngine.shared.flush()
        finishCurrentSet()
        syncActivity()
    }

    /// Didn't do this set at all — kid woke up, phone rang, shoulder said no. Move on without
    /// logging it, so history says what actually happened rather than inventing a set you skipped.
    ///
    /// Different from `endSetEarly`, which logs the reps you *did* get.
    func skipCurrentSet() {
        guard isInSet, let id = activeSetLogID else { return }
        ToneEngine.shared.flush()
        onSetSkipped?(id)
        justFinishedSetLogID = nil
        justFinishedTargetReps = nil
        advance()
        syncActivity()
    }

    private var isInSet: Bool {
        switch phase {
        case .countIn, .rep, .repReset, .sideSwitch, .timedWork: true
        default: false
        }
    }

    #if DEBUG
    /// Test seam: run the plan without the audio engine or the wall clock, so the state machine
    /// can be stepped a virtual second at a time. A full workout is ~2,000 ticks and runs instantly,
    /// where driving the same thing through the UI would take half an hour of real time.
    func primeForTesting() {
        // Same entry point as start(), minus the audio and the clock — otherwise the seam would
        // test a code path the app never takes.
        index = resumeIndex
        beginSegment()
    }

    func tickForTesting() {
        tick()
    }
    #endif

    // MARK: Tick loop

    private func startTicking() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard !isPaused else { return }
        defer { syncActivity() }

        switch phase {
        case .idle, .finished:
            return

        case .countIn(let remaining):
            if remaining <= 1 {
                beginReps()
            } else {
                phase = .countIn(remaining: remaining - 1)
                ToneEngine.shared.play(.countIn)
            }

        case .rep(let index, let total, let side, let motion, let remaining):
            if remaining <= 1 {
                advanceMotion(repIndex: index, total: total, side: side, after: motion)
            } else {
                phase = .rep(index: index, total: total, side: side, motion: motion, remaining: remaining - 1)
            }

        case .repReset(let remaining):
            if remaining <= 1 {
                nextRep()
            } else {
                phase = .repReset(remaining: remaining - 1)
            }

        case .sideSwitch(let remaining):
            if remaining <= 1 {
                startSide(.right)
            } else {
                phase = .sideSwitch(remaining: remaining - 1)
            }

        case .timedWork(let remaining):
            if remaining <= 1 {
                completeTimedWork()
            } else {
                phase = .timedWork(remaining: remaining - 1)
            }

        case .gap(let kind, let remaining):
            if remaining <= 1 {
                advance()
            } else {
                let next = remaining - 1
                phase = .gap(kind: kind, remaining: next)
                // Only a transition auto-starts, so only it warns.
                if kind == .transition, next == getReadyWarning {
                    ToneEngine.shared.play(.getReady)
                }
            }
        }
    }

    // MARK: Segment machinery

    private func beginSegment() {
        guard index < segments.count else {
            phase = .finished
            ToneEngine.shared.play(.workoutDone)
            Haptics.success()
            // Let the fanfare actually play before the audio engine is torn down.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.stop()
            }
            return
        }

        switch segments[index] {
        case .set(let id):
            activeSetLogID = id
            completedReps = 0
            currentSide = nil
            phaseTotal = countInSeconds
            phase = .countIn(remaining: countInSeconds)
            ToneEngine.shared.play(.countIn)

        case .gap(let kind, let seconds):
            activeSetLogID = nil
            phaseTotal = max(seconds, 1)
            phase = .gap(kind: kind, remaining: seconds)
            // Each cooldown sounds different: you shouldn't have to look at the phone to know
            // whether you're resting or moving straight into the next exercise.
            switch kind {
            case .setRest: ToneEngine.shared.play(.restStart)
            case .supersetSwap: ToneEngine.shared.play(.swapStart)
            case .transition: ToneEngine.shared.play(.transition)
            }
        }
    }

    private func advance() {
        index += 1
        beginSegment()
    }

    /// Which side is being worked. Read by the display during timed holds, where the side isn't
    /// carried in the phase itself.
    private(set) var currentSide: Side?

    private var currentExercise: Exercise? { setLog(activeSetLogID)?.exercise }

    /// Reps prescribed for the current set (per side, for unilateral work). Read by the display so
    /// the rep counter can stay on screen through resets and holds instead of blinking out.
    var targetReps: Int {
        guard let log = setLog(activeSetLogID) else { return 0 }
        return max(log.reps, 1)
    }

    private func beginReps() {
        guard let exercise = currentExercise else { return advance() }
        startSide(exercise.isUnilateral ? .left : nil)
    }

    /// Starts a side of a set — reps or a timed hold. Timed work is unilateral too (a side plank
    /// is 30s a side, not 30s and done), so it goes through the same side machinery.
    private func startSide(_ side: Side?) {
        guard let exercise = currentExercise else { return }
        currentSide = side
        completedReps = 0
        if side == .right { ToneEngine.shared.play(.start) }

        if exercise.isTimed {
            let seconds = setLog(activeSetLogID)?.durationSeconds ?? 30
            phaseTotal = max(seconds, 1)
            phase = .timedWork(remaining: seconds)
            if side != .right { ToneEngine.shared.play(.start) }
        } else {
            beginRep(1)
        }
    }

    /// A timed block just ended: switch sides if there's another one to do, else finish the set.
    private func completeTimedWork() {
        guard let exercise = currentExercise else { return finishCurrentSet() }
        if exercise.isUnilateral, currentSide == .left {
            phaseTotal = max(exercise.sideSwitchSeconds, 1)
            phase = .sideSwitch(remaining: max(exercise.sideSwitchSeconds, 1))
            ToneEngine.shared.play(.sideSwitch)
        } else {
            finishCurrentSet()
        }
    }

    private func beginRep(_ repIndex: Int) {
        guard let exercise = currentExercise else { return }
        let tempo = setLog(activeSetLogID)?.tempoActual ?? exercise.defaultTempo

        // A curl starts with your arm straight — the first move is the LIFT, not the lower. Opening
        // every rep with the eccentric was correct for a bench press and backwards for 20 of the 32
        // exercises in the library.
        if exercise.startsAtBottom {
            let up = max(tempo.concentric, 1)
            phaseTotal = up
            phase = .rep(index: repIndex, total: targetReps, side: currentSide, motion: .up, remaining: up)
            ToneEngine.shared.play(.concentric)
        } else {
            let down = max(tempo.eccentric, 1)
            phaseTotal = down
            phase = .rep(index: repIndex, total: targetReps, side: currentSide, motion: .down, remaining: down)
            ToneEngine.shared.play(.eccentric)
        }
    }

    /// Walks a rep through DOWN → bottom hold → UP → top hold, skipping any phase set to 0.
    private func advanceMotion(repIndex: Int, total: Int, side: Side?, after motion: Motion) {
        guard let exercise = currentExercise else { return }
        let tempo = setLog(activeSetLogID)?.tempoActual ?? exercise.defaultTempo

        func go(_ next: Motion, _ seconds: Int, _ cue: ToneEngine.Cue?) {
            phaseTotal = max(seconds, 1)
            phase = .rep(index: repIndex, total: total, side: side, motion: next, remaining: seconds)
            if let cue { ToneEngine.shared.play(cue) }
        }

        // Two cycles, depending on where the movement starts. The stretch always gets its
        // turnaround beat — it's just at the END of the rep on a bottom-start movement.
        if exercise.startsAtBottom {
            // Curl: LIFT → squeeze → LOWER → stretch → next rep.
            switch motion {
            case .up:
                if tempo.topPause > 0 {
                    go(.topHold, tempo.topPause, .hold)
                } else {
                    go(.down, max(tempo.eccentric, 1), .eccentric)
                }
            case .topHold:
                go(.down, max(tempo.eccentric, 1), .eccentric)
            case .down:
                go(.bottomHold, max(tempo.bottomPause, Self.minimumTurnaroundSeconds), .hold)
            case .bottomHold:
                completeRep(repIndex)
            }
        } else {
            // Bench: LOWER → stretch → PRESS → squeeze → next rep.
            switch motion {
            case .down:
                go(.bottomHold, max(tempo.bottomPause, Self.minimumTurnaroundSeconds), .hold)
            case .bottomHold:
                go(.up, max(tempo.concentric, 1), .concentric)
            case .up:
                if tempo.topPause > 0 {
                    go(.topHold, tempo.topPause, .hold)
                } else {
                    completeRep(repIndex)
                }
            case .topHold:
                completeRep(repIndex)
            }
        }
    }

    private func completeRep(_ repIndex: Int) {
        completedReps = repIndex
        guard let exercise = currentExercise else { return }

        if repIndex >= targetReps {
            // Unilateral: the second half of the set is the other side.
            if exercise.isUnilateral, currentSide == .left {
                phaseTotal = max(exercise.sideSwitchSeconds, 1)
                phase = .sideSwitch(remaining: max(exercise.sideSwitchSeconds, 1))
                ToneEngine.shared.play(.sideSwitch)
            } else {
                finishCurrentSet()
            }
            return
        }

        let reset = exercise.repResetSeconds
        if reset > 0 {
            phaseTotal = reset
            phase = .repReset(remaining: reset)
        } else {
            nextRep()   // continuous tension — straight into the next rep
        }
    }

    private func nextRep() {
        beginRep(completedReps + 1)
    }

    private func finishCurrentSet() {
        ToneEngine.shared.play(.setComplete)
        Haptics.logged()

        if let id = activeSetLogID {
            // Grab the target before onSetCompleted overwrites reps with the actual count.
            justFinishedTargetReps = (currentExercise?.isTimed ?? false) ? nil : targetReps
            justFinishedSetLogID = id
            // Hand the actual rep count back so a set cut short logs what really happened.
            onSetCompleted?(id, max(completedReps, 0))
        }
        advance()
    }
}
