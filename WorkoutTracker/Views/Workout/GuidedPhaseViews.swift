import SwiftData
import SwiftUI

/// Inside a set. Big enough to read from the floor, mid-rep, without your glasses.
/// `LEFT · Rep 3/10 · DOWN 4` — side, rep, phase and count, at a glance.
struct WorkPhaseView: View {
    let guide: GuidedSession

    /// Identity of the current phase. Changing it re-creates the ring, which is what makes it
    /// snap to full rather than animate up from the previous phase's leftover position.
    private var phaseKey: String {
        switch guide.phase {
        case .idle: "idle"
        case .finished: "finished"
        case .countIn: "countIn"
        case .rep(let index, _, let side, let motion, _):
            "rep-\(index)-\(side?.rawValue ?? "-")-\(motion.rawValue)"
        case .repReset: "reset-\(guide.completedReps)"
        case .sideSwitch: "switch"
        case .timedWork: "timed-\(guide.currentSide?.rawValue ?? "-")"
        case .gap(let kind, _): "gap-\(kind)"
        }
    }

    /// The rep counter must persist across resets and holds. Hiding it made the whole stack jump
    /// every time a rep ended.
    private var repLine: (index: Int, total: Int, side: GuidedSession.Side?)? {
        switch guide.phase {
        case .rep(let index, let total, let side, _, _):
            (index, total, side)
        case .repReset:
            // Between reps: keep showing the rep you just finished, not a blank.
            (max(guide.completedReps, 1), guide.targetReps, guide.currentSide)
        default:
            nil
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            if let exercise = guide.setLog(guide.activeSetLogID)?.exercise {
                Text(exercise.name.uppercased())
                    .font(Theme.rounded(14, weight: .bold))
                    .kerning(1.2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            // Fixed height, always present: the row holds its space even when there's nothing to
            // put in it, so nothing below shifts as phases change.
            HStack(spacing: 8) {
                if let line = repLine {
                    if let side = line.side {
                        Text(side.rawValue)
                            .font(Theme.rounded(20, weight: .heavy))
                            .foregroundStyle(Theme.accent)
                    }
                    Text("Rep \(line.index)/\(line.total)")
                        .font(Theme.rounded(20, weight: .bold))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("guidedRepLabel")
                } else if case .timedWork = guide.phase, let side = guide.currentSide {
                    Text(side.rawValue)
                        .font(Theme.rounded(20, weight: .heavy))
                        .foregroundStyle(Theme.accent)
                }
            }
            .frame(height: 26)

            Group {
                switch guide.phase {
                case .countIn(let remaining):
                    TimerRing(
                        remaining: remaining,
                        total: guide.phaseTotal,
                        caption: "Ready",
                        // Where to BE when the count-in ends. Without this you can't tell whether a
                        // rep starts at the top or the bottom, and the first move is a guess.
                        subtitle: guide.startCue,
                        isPaused: guide.isPaused,
                        phaseKey: phaseKey
                    )

                case .rep(_, _, _, let motion, let remaining):
                    // A hold is the ring at empty with the word HOLD. No countdown — you're
                    // squeezing at the bottom of the rep, not reading a number.
                    let isHold = motion == .bottomHold || motion == .topHold
                    TimerRing(
                        remaining: remaining,
                        total: guide.phaseTotal,
                        // The exercise's own word: PRESS/LOWER, CURL/LOWER, PULL/RELEASE.
                        caption: isHold ? "Hold" : guide.word(for: motion),
                        isPaused: guide.isPaused,
                        drained: isHold,
                        phaseKey: phaseKey
                    )

                case .repReset(let remaining):
                    // No bar for a 1–3s reset. Like the hold: the empty ring *is* the signal.
                    TimerRing(
                        remaining: remaining,
                        total: guide.phaseTotal,
                        caption: "Reset",
                        isPaused: guide.isPaused,
                        drained: true,
                        drainedTint: .secondary,
                        phaseKey: phaseKey
                    )

                case .sideSwitch(let remaining):
                    TimerRing(
                        remaining: remaining,
                        total: guide.phaseTotal,
                        caption: "Switch",
                        subtitle: "Now the right",
                        isPaused: guide.isPaused,
                        phaseKey: phaseKey
                    )

                case .timedWork(let remaining):
                    TimerRing(
                        remaining: remaining,
                        total: guide.phaseTotal,
                        caption: "Work",
                        isPaused: guide.isPaused,
                        phaseKey: phaseKey
                    )

                default:
                    EmptyView()
                }
            }

            // Reserve the space rather than inserting/removing it — otherwise pausing shunts the
            // ring up the screen.
            // The container reserves the height so pausing doesn't shunt the ring up the screen,
            // but the label itself is genuinely absent when not paused — an invisible-but-present
            // label would still be read out by VoiceOver.
            ZStack {
                if guide.isPaused {
                    Label("Paused", systemImage: "pause.circle.fill")
                        .font(Theme.rounded(15, weight: .bold))
                        .foregroundStyle(.orange)
                }
            }
            .frame(height: 20)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A gap: rest, superset swap, or transition. Always the same three things —
/// the countdown, the log card for the set you just finished, and what's coming next.
struct GapView: View {
    let guide: GuidedSession
    let kind: GuidedSession.GapKind
    let remaining: Int
    let context: ModelContext

    private var justFinished: SetLog? { guide.setLog(guide.justFinishedSetLogID) }

    /// Short enough to fit inside the ring. "Swap — superset" overflowed it; the superset detail
    /// belongs on the next-up card, not wrapped around a 150pt circle.
    private var title: String {
        switch kind {
        case .setRest: "Rest"
        case .supersetSwap: "Swap"
        case .transition: "Next"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                GapRing(
                    remaining: remaining,
                    total: guide.phaseTotal,
                    caption: title,
                    isPaused: guide.isPaused,
                    phaseKey: "\(kind)-\(guide.phaseTotal)-\(guide.completedSetCount)"
                )

                if guide.isPaused {
                    Label("Paused", systemImage: "pause.circle.fill")
                        .font(Theme.rounded(14, weight: .bold))
                        .foregroundStyle(.orange)
                }

                // Log the set you just did — one tap on difficulty is all that's needed.
                // A set abandoned before its first rep was never logged, so there's nothing here.
                if let justFinished, justFinished.isCompleted {
                    GapLogCard(
                        setLog: justFinished,
                        context: context,
                        targetReps: guide.justFinishedTargetReps
                    )
                }

                if let next = guide.nextSetLog, let exercise = next.exercise {
                    NextUpCard(
                        exercise: exercise,
                        set: next,
                        autoStarts: kind == .transition,
                        context: context
                    )
                }
            }
            .padding(.vertical, 8)
        }
    }

}

/// The set you just finished. Three questions, in the order you'd actually ask them:
/// how was it, how many did you really get, and did the tempo survive.
struct GapLogCard: View {
    @Bindable var setLog: SetLog
    let context: ModelContext
    /// What the plan asked for, so "9 of 12" is legible at a glance.
    var targetReps: Int?

    private var isTimed: Bool { setLog.exercise?.isTimed ?? false }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                header

                // 1. How was it? One tap, and the only thing that's strictly required.
                VStack(alignment: .leading, spacing: 6) {
                    Text("How hard was it?")
                        .font(Theme.rounded(13, weight: .bold))
                    // These two are DIFFERENT questions and people conflate them: effort is how
                    // close to failure you were; tempo is whether the cadence survived. A hard set
                    // that held tempo is the set that earns you the weight.
                    Text("Effort only — reps left in the tank, not whether your form held.")
                        .font(Theme.rounded(11, weight: .medium))
                        .foregroundStyle(.secondary)
                    DifficultyPicker(
                        difficulty: Binding(
                            get: { setLog.difficulty },
                            set: {
                                setLog.difficulty = $0
                                setLog.updatedAt = Date()
                                try? context.save()
                                Haptics.tick()
                            }
                        ),
                        idPrefix: "gapDifficulty"
                    )
                }

                // 2. What did you actually get? Pre-filled with what the timer counted.
                repsRow

                // 3. Did the tempo hold? Effort and form are different questions — a hard set can
                // still be clean, and that's precisely the set that earns you the weight.
                TempoHeldToggle(held: Binding(
                    get: { setLog.tempoHeld },
                    set: {
                        setLog.tempoHeld = $0
                        setLog.updatedAt = Date()
                        try? context.save()
                        Haptics.tick()
                    }
                ))

                // When you say it was too hard, that's exactly when tempo most often goes — so ask,
                // rather than quietly assuming it held.
                if setLog.difficulty == .hard && setLog.tempoHeld {
                    Text("Sure the tempo held? Rushed reps don't count toward the next weight.")
                        .font(Theme.rounded(11, weight: .medium))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Label("Just done", systemImage: "checkmark.circle.fill")
                .font(Theme.rounded(13, weight: .bold))
                .foregroundStyle(.green)
            Spacer()
            Text(setLog.exercise?.name ?? "")
                .font(Theme.rounded(13, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    /// Reps beside the load, with the target spelled out — "9 of 12 planned" is the number you're
    /// actually correcting, and the app should say what it expected.
    private var repsRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(isTimed ? "Seconds held" : "Reps you got")
                    .font(Theme.rounded(13, weight: .bold))
                if let targetReps, !isTimed {
                    Text("· \(targetReps) planned")
                        .font(Theme.rounded(12, weight: .medium))
                        .foregroundStyle(setLog.reps < targetReps ? .orange : .secondary)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                if isTimed {
                    BigStepper(
                        value: Double(setLog.durationSeconds ?? 0),
                        unit: "sec",
                        step: 5,
                        range: 0...600,
                        idPrefix: "gapReps",
                        onChange: { setLog.durationSeconds = Int($0); setLog.updatedAt = Date(); try? context.save() }
                    )
                } else {
                    BigStepper(
                        value: Double(setLog.reps),
                        unit: "reps",
                        step: 1,
                        range: 0...100,
                        idPrefix: "gapReps",
                        onChange: { setLog.reps = Int($0); setLog.updatedAt = Date(); try? context.save() }
                    )
                }

                if (setLog.exercise?.loadType ?? .dumbbell).tracksWeight {
                    BigStepper(
                        value: setLog.weight,
                        unit: setLog.exercise?.loadType.loadUnit ?? "lb",
                        step: setLog.exercise?.loadType.increment ?? 5,
                        range: 0...300,
                        idPrefix: "gapWeight",
                        onChange: { setLog.weight = $0; setLog.updatedAt = Date(); try? context.save() }
                    )
                }
            }
        }
    }
}

/// What to get ready for — so you can set the bench, and pick the load, before the timer runs out.
struct NextUpCard: View {
    let exercise: Exercise
    @Bindable var set: SetLog
    let autoStarts: Bool
    let context: ModelContext

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("NEXT UP")
                        .font(Theme.rounded(11, weight: .bold))
                        .kerning(1.2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if autoStarts {
                        Pill(text: "Auto-starts", systemImage: "bolt.fill", tint: Theme.accent)
                    }
                }

                Text(exercise.name)
                    .font(Theme.rounded(20, weight: .bold))

                HStack(spacing: 5) {
                    Pill(text: "Set \(set.setIndex)", tint: Theme.accent)
                    if !exercise.defaultTempo.isUnspecified {
                        Pill(text: exercise.defaultTempo.display, systemImage: "metronome")
                    }
                    if exercise.isUnilateral {
                        Pill(text: "Per side", systemImage: "arrow.left.arrow.right")
                    }
                }

                if !exercise.startCue.isEmpty {
                    Label(exercise.startCue, systemImage: "figure.stand")
                        .font(Theme.rounded(12, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let cue = exercise.formCues.first {
                    Label(cue, systemImage: "checkmark")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                // Set the load for what's coming, while you're resting anyway. Without this the
                // guided run would drive whatever weight happened to be prefilled — including 0
                // on an exercise you've never done.
                if exercise.loadType.tracksWeight, !exercise.isTimed {
                    HStack(spacing: 8) {
                        Text("Load")
                            .font(Theme.rounded(12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        if exercise.loadType == .band {
                            BigStepper(
                                value: set.loadValue ?? 1,
                                unit: "level",
                                step: 1,
                                range: 1...10,
                                idPrefix: "nextUpLoad",
                                onChange: { set.loadValue = $0; set.updatedAt = Date(); try? context.save() }
                            )
                        } else {
                            BigStepper(
                                value: set.weight,
                                unit: exercise.loadType.loadUnit,
                                step: exercise.loadType.increment,
                                range: 0...300,
                                idPrefix: "nextUpLoad",
                                onChange: { set.weight = $0; set.updatedAt = Date(); try? context.save() }
                            )
                        }
                    }
                }
            }
        }
    }
}
