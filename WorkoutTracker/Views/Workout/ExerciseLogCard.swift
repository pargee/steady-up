import SwiftData
import SwiftUI

/// One exercise inside the active workout. Only the set you're on is expanded; everything
/// else collapses to a one-line summary so you're never scrolling to find your place.
struct ExerciseLogCard: View {
    let group: ExerciseGroup
    let session: WorkoutSession

    @Environment(\.modelContext) private var context
    @State private var focusedSetID: UUID?
    @State private var showingCues = false
    @State private var showingSets = false
    @State private var showingSwap = false

    /// Any set logged means you're working by hand — show the per-set rows.
    private var hasStarted: Bool { group.sets.contains(where: \.isCompleted) }

    /// Before you start, three near-identical set rows per exercise is a wall of controls you don't
    /// need: every set gets the same load anyway. One load, one rep target, and the detail is one
    /// tap away.
    private var showsSetRows: Bool { showingSets || hasStarted }

    private var pendingSets: [SetLog] { group.sets.filter { !$0.isCompleted } }

    private var exercise: Exercise { group.exercise }

    private var lastTime: SetLog? {
        WorkoutService.lastPerformance(of: exercise, before: session, context: context)
    }

    /// After a swap the slot's plan still describes the exercise that *used* to be here, so its rep
    /// range must not be forced onto the new movement — a rear-delt raise gets its own.
    private var isSwapped: Bool { group.planned?.exercise?.id != exercise.id }

    private var recommendation: ProgressionEngine.Recommendation {
        ProgressionService.recommendation(
            for: exercise,
            plannedRepLow: isSwapped ? nil : group.planned?.repRangeLow,
            plannedRepHigh: isSwapped ? nil : group.planned?.repRangeHigh,
            excluding: session,
            context: context
        )
    }

    /// The set the user is working on: their explicit pick, else the first unlogged set.
    private var activeSetID: UUID? {
        if let focusedSetID, group.sets.contains(where: { $0.id == focusedSetID }) {
            return focusedSetID
        }
        return group.sets.first { !$0.isCompleted }?.id
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                header

                if showsSetRows {
                    VStack(spacing: 8) {
                        ForEach(group.sets) { set in
                            if set.id == activeSetID {
                                ActiveSetRow(
                                    set: set,
                                    exercise: exercise,
                                    onLog: { logSet(set) }
                                )
                                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                            } else {
                                CollapsedSetRow(set: set, exercise: exercise) {
                                    withAnimation(.snappy(duration: 0.25)) { focusedSetID = set.id }
                                }
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            let new = WorkoutService.addSet(for: exercise, in: session, context: context)
                            withAnimation(.snappy) { focusedSetID = new.id }
                        } label: {
                            Label("Add Set", systemImage: "plus")
                        }
                        .buttonStyle(SoftButtonStyle(tint: .secondary))

                        // Life happens. A set you didn't do is removed, not logged as a zero —
                        // a 0-rep set would drag your averages down as if you'd failed it.
                        if let next = pendingSets.first {
                            Button {
                                withAnimation { WorkoutService.delete(next, context: context) }
                            } label: {
                                Label("Skip Set", systemImage: "forward.end")
                            }
                            .buttonStyle(SoftButtonStyle(tint: .secondary))
                            .accessibilityIdentifier("skipSetButton")
                        }
                    }
                } else {
                    // Pre-flight: one load and one rep target for the whole exercise. Every set gets
                    // the same numbers anyway, so three near-identical rows is just noise.
                    QuickLoadRow(sets: pendingSets, exercise: exercise)

                    Button {
                        withAnimation(.snappy(duration: 0.25)) { showingSets = true }
                    } label: {
                        Label("Log Sets by Hand", systemImage: "list.bullet")
                    }
                    .buttonStyle(SoftButtonStyle(tint: .secondary))
                    .accessibilityIdentifier("expandSetsButton")
                }
            }
        }
        .opacity(group.isComplete ? 0.72 : 1)
        .sheet(isPresented: $showingSwap) {
            SwapExerciseSheet(exercise: exercise, session: session)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(exercise.name)
                        .font(Theme.rounded(19, weight: .bold))
                    HStack(spacing: 5) {
                        if let planned = group.planned {
                            Text(planned.prescription)
                                .font(Theme.rounded(12, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        if exercise.isUnilateral {
                            Pill(text: "Per side", systemImage: "arrow.left.arrow.right")
                        }
                        if let group = group.planned?.supersetGroup {
                            Pill(text: "Superset \(group)", tint: Theme.supersetTint(group), filled: true)
                        }
                    }
                }
                Spacer(minLength: 8)
                if group.isComplete {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title3)
                        .foregroundStyle(.green)
                } else {
                    // No bands yet? Tweaked shoulder? Decide it here, for today only — the program
                    // itself doesn't change.
                    Menu {
                        Button {
                            showingSwap = true
                        } label: {
                            Label("Swap Exercise…", systemImage: "arrow.triangle.2.circlepath")
                        }
                        Button(role: .destructive) {
                            withAnimation {
                                WorkoutService.skipExercise(exercise, in: session, context: context)
                            }
                        } label: {
                            Label("Skip Today", systemImage: "xmark.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("exerciseMenu-\(exercise.seedID ?? exercise.name)")
                }
            }

            // What you did last time, and what the engine says to do about it.
            RecommendationBanner(
                recommendation: recommendation,
                lastSummary: lastTime?.summary,
                lastTempoBroke: lastTime.map { !$0.tempoHeld } ?? false
            )

            if !exercise.formCues.isEmpty || exercise.demoURL != nil {
                cues
            }
        }
    }

    private var cues: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy(duration: 0.25)) { showingCues.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Text("Form Cues")
                        .font(Theme.rounded(12, weight: .bold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(showingCues ? 90 : 0))
                }
                .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)

            if showingCues {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(exercise.formCues, id: \.self) { cue in
                        Label(cue, systemImage: "checkmark")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let demo = exercise.demoURL, let url = URL(string: demo) {
                        Link(destination: url) {
                            Label("Watch a Demo", systemImage: "play.rectangle.fill")
                                .font(Theme.rounded(12, weight: .semibold))
                        }
                        .padding(.top, 2)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func logSet(_ set: SetLog) {
        WorkoutService.log(set, context: context)
        // Auto-advance to the next unlogged set so logging is a single tap per set.
        withAnimation(.snappy(duration: 0.3)) {
            focusedSetID = group.sets.first { !$0.isCompleted && $0.id != set.id }?.id
        }
    }
}

/// One load + one rep target, applied to every set of the exercise at once. This is what the
/// pre-flight is actually for: committing to today's weight.
struct QuickLoadRow: View {
    let sets: [SetLog]
    let exercise: Exercise
    @Environment(\.modelContext) private var context

    private var first: SetLog? { sets.first }

    var body: some View {
        HStack(spacing: 10) {
            if exercise.loadType.tracksWeight, !exercise.isTimed {
                if exercise.loadType == .band {
                    BigStepper(
                        value: first?.loadValue ?? 1,
                        unit: "level",
                        step: 1,
                        range: 1...10,
                        idPrefix: "quickLoad",
                        onChange: { value in apply { $0.loadValue = value } }
                    )
                } else {
                    BigStepper(
                        value: first?.weight ?? 0,
                        unit: exercise.loadType.loadUnit,
                        step: exercise.loadType.increment,
                        range: 0...300,
                        idPrefix: "quickLoad",
                        onChange: { value in apply { $0.weight = value } }
                    )
                }
            }

            if exercise.isTimed {
                BigStepper(
                    value: Double(first?.durationSeconds ?? 30),
                    unit: "sec",
                    step: 5,
                    range: 5...600,
                    idPrefix: "quickReps",
                    onChange: { value in apply { $0.durationSeconds = Int(value) } }
                )
            } else {
                BigStepper(
                    value: Double(first?.reps ?? 0),
                    unit: "reps",
                    step: 1,
                    range: 0...100,
                    idPrefix: "quickReps",
                    onChange: { value in apply { $0.reps = Int(value) } }
                )
            }

            Spacer(minLength: 0)
        }
    }

    /// Applies to every set that hasn't been logged yet — never rewrites a set you already did.
    private func apply(_ change: (SetLog) -> Void) {
        for set in sets where !set.isCompleted {
            change(set)
            set.updatedAt = Date()
        }
        try? context.save()
    }
}

/// A logged (or not-yet-focused) set, as a compact tappable line.
struct CollapsedSetRow: View {
    let set: SetLog
    let exercise: Exercise
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                SetIndexBadge(index: set.setIndex, isComplete: set.isCompleted)

                Text(set.isCompleted ? set.summary : "Set \(set.setIndex)")
                    .font(Theme.rounded(14, weight: .semibold))
                    .foregroundStyle(set.isCompleted ? .primary : .secondary)

                if set.isCompleted {
                    Image(systemName: set.difficulty.glyph)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(set.difficulty.tint)
                    if !set.tempoHeld {
                        Pill(text: "Tempo broke", tint: .orange)
                    }
                    if set.isCalibration {
                        Pill(text: "Calibration", tint: .secondary)
                    }
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(Theme.well.opacity(set.isCompleted ? 1 : 0.5), in: .rect(cornerRadius: Theme.controlRadius))
        }
        .buttonStyle(.plain)
    }
}

struct SetIndexBadge: View {
    let index: Int
    let isComplete: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(isComplete ? AnyShapeStyle(Color.green.opacity(0.18)) : AnyShapeStyle(Theme.card))
                .frame(width: 26, height: 26)
            if isComplete {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(.green)
            } else {
                Text("\(index)")
                    .font(Theme.numeral(12, weight: .heavy))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
