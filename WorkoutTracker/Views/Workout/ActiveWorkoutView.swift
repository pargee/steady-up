import SwiftData
import SwiftUI

/// The logging screen. One card per exercise; within a card only the set you're on is expanded.
struct ActiveWorkoutView: View {
    @Bindable var session: WorkoutSession
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var confirmFinish = false
    @State private var confirmDiscard = false
    @State private var showingGuided = false

    /// Built from the sets' slots, not from the routine — so a swapped-in exercise appears in the
    /// right place and a skipped one is genuinely gone. The routine is where the day came from; the
    /// sets are what the day *is*.
    private var groups: [ExerciseGroup] {
        GuidedSession.slots(for: session).map { slot in
            ExerciseGroup(
                exercise: slot.exercise,
                planned: session.routine?.orderedExercises.first { $0.order == slot.order },
                sets: slot.sets
            )
        }
    }

    private var completedCount: Int { (session.setLogs ?? []).filter(\.isCompleted).count }
    private var totalCount: Int { (session.setLogs ?? []).count }
    private var pendingCount: Int { totalCount - completedCount }

    /// Exercises whose next set has no load or no reps set. Starting the guided run on these would
    /// count you through eight reps of nothing — the timer doesn't know the dumbbell is imaginary.
    private var unsetExercises: [Exercise] {
        groups.compactMap { group in
            guard let next = group.sets.first(where: { !$0.isCompleted }) else { return nil }
            let exercise = group.exercise
            if exercise.isTimed {
                return (next.durationSeconds ?? 0) > 0 ? nil : exercise
            }
            if next.reps <= 0 { return exercise }
            switch exercise.loadType {
            case .dumbbell, .vestBodyweight:
                return next.weight <= 0 ? exercise : nil
            case .band:
                return (next.loadValue ?? 0) <= 0 ? exercise : nil
            case .bodyweight:
                return nil   // nothing to load
            }
        }
    }

    private var canStartGuided: Bool { unsetExercises.isEmpty && pendingCount > 0 }

    /// Consecutive exercises sharing a superset label, so the list reads the way the workout runs.
    private var blocks: [[ExerciseGroup]] {
        var result: [[ExerciseGroup]] = []
        for group in groups {
            let label = group.planned?.supersetGroup
            if let label,
               let last = result.last,
               last.first?.planned?.supersetGroup == label {
                result[result.count - 1].append(group)
            } else {
                result.append([group])
            }
        }
        return result
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.gutter) {
                    WorkoutProgressHeader(
                        session: session,
                        completed: completedCount,
                        total: totalCount
                    )

                    // The start button comes FIRST. The warm-up sits below it — it's a reference,
                    // not a gate, and you've usually done it before you pick the phone up.
                    Button {
                        showingGuided = true
                    } label: {
                        Label(completedCount > 0 ? "Resume Guided Workout" : "Start Guided Workout",
                              systemImage: "waveform")
                    }
                    .buttonStyle(ProminentButtonStyle())
                    .disabled(!canStartGuided)
                    .opacity(canStartGuided ? 1 : 0.5)
                    .accessibilityIdentifier("startGuidedButton")

                    if let missing = unsetExercises.first {
                        // Refuse to start rather than silently count reps of an imaginary dumbbell.
                        Label(
                            unsetExercises.count == 1
                                ? "Set a load for \(missing.name) first."
                                : "\(unsetExercises.count) exercises still need a load — starting with \(missing.name).",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(Theme.rounded(12, weight: .semibold))
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("missingLoadWarning")
                    } else {
                        Text("Counts every rep at tempo, switches sides, rests you between sets. You can change loads during the rests.")
                            .font(Theme.rounded(12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }

                    WarmupCard(session: session)

                    // Grouped by superset, so the list reads the way the workout actually runs.
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                        if block.count > 1, let label = block.first?.planned?.supersetGroup {
                            SupersetBlock(label: label, groups: block, session: session)
                        } else if let group = block.first {
                            ExerciseLogCard(group: group, session: session)
                        }
                    }

                    // Only once there's something to finish. During load setup there's nothing to
                    // save, and offering to "Finish" a workout you haven't started is nonsense.
                    if completedCount > 0 {
                        Button {
                            confirmFinish = true
                        } label: {
                            Label("Finish Workout", systemImage: "checkmark.circle.fill")
                        }
                        .buttonStyle(ProminentButtonStyle())
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 40)
            }
            .background(Theme.background)
            .navigationTitle((session.focusLabel.components(separatedBy: " — ").first ?? "Workout").sentenceCased)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Discard", role: .destructive) { confirmDiscard = true }
                        .tint(.red)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Finish") { confirmFinish = true }
                        .font(.body.weight(.semibold))
                }
            }
            .confirmationDialog(
                pendingCount > 0
                    ? "\(pendingCount) set\(pendingCount == 1 ? "" : "s") still unlogged — they'll be dropped."
                    : "Finish this workout?",
                isPresented: $confirmFinish,
                titleVisibility: .visible
            ) {
                Button("Finish Workout") {
                    WorkoutService.finish(session, context: context)
                    dismiss()
                }
                Button("Keep Going", role: .cancel) {}
            }
            .fullScreenCover(isPresented: $showingGuided) {
                GuidedSessionView(session: session)
            }
            .confirmationDialog(
                "Discard this workout? Nothing will be saved.",
                isPresented: $confirmDiscard,
                titleVisibility: .visible
            ) {
                Button("Discard", role: .destructive) {
                    WorkoutService.discard(session, context: context)
                    dismiss()
                }
                Button("Keep Going", role: .cancel) {}
            }
        }
    }
}

/// An exercise plus the sets logged against it in this session.
struct ExerciseGroup: Identifiable {
    let exercise: Exercise
    let planned: RoutineExercise?
    let sets: [SetLog]

    var id: UUID { exercise.id }
    var isComplete: Bool { sets.allSatisfy(\.isCompleted) }
}

/// Time remaining + a progress bar that fills as sets are logged.
///
/// Counts *down*, like every other timer in the app. The baseline is the real length of the plan —
/// every rep at its tempo, every rest, every switch — not a nominal "30 minutes".
struct WorkoutProgressHeader: View {
    let session: WorkoutSession
    let completed: Int
    let total: Int

    private var fraction: Double {
        total == 0 ? 0 : Double(completed) / Double(total)
    }

    /// Time left is the work still *undone* — not a stopwatch counting up from when you tapped
    /// Start. It only moves when you log a set.
    private var remaining: Int { GuidedSession.remainingSeconds(for: session) }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(clock(remaining))
                            .font(Theme.numeral(30))
                            .contentTransition(.numericText(countsDown: true))
                            .animation(.snappy(duration: 0.3), value: remaining)
                        Text("of work left")
                            .font(Theme.rounded(12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(completed)/\(total) sets")
                        .font(Theme.rounded(14, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                // Wall-clock elapsed is still worth knowing — it just isn't the countdown.
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text("\(clock(elapsedSeconds)) elapsed")
                        .font(Theme.rounded(11, weight: .medium))
                        .foregroundStyle(.tertiary)
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.well)
                        Capsule()
                            .fill(Theme.accentGradient)
                            .frame(width: max(0, proxy.size.width * fraction))
                            .animation(.spring(duration: 0.4), value: fraction)
                    }
                }
                .frame(height: 8)

                Pill(text: session.variant.label, systemImage: "timer", tint: Theme.accent)
            }
        }
    }

    private var elapsedSeconds: Int {
        let start = session.startTime ?? session.date
        return max(0, Int(Date().timeIntervalSince(start)))
    }

    private func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

#Preview {
    let container = ModelContainer.preview
    let context = container.mainContext
    let schedule = try! context.fetch(FetchDescriptor<WeeklySchedule>()).first!
    let day = schedule.day(for: .monday)!
    let session = WorkoutService.startSession(
        routine: day.routineFull!,
        focusLabel: day.focusLabel,
        variant: .full,
        context: context
    )
    return ActiveWorkoutView(session: session)
        .modelContainer(container)
}
