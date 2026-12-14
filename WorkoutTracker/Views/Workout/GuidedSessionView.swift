import SwiftData
import SwiftUI

/// The hands-free run of a workout. Two modes, and nothing else:
/// **inside a set** the screen just tells you what to do; **in a gap** you rest and log.
struct GuidedSessionView: View {
    @Bindable var session: WorkoutSession
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var guide: GuidedSession?
    @State private var confirmExit = false
    @State private var confirmEndSet = false

    var body: some View {
        ZStack {
            backdrop.ignoresSafeArea()

            if let guide {
                VStack(spacing: 0) {
                    header(guide)

                    switch guide.phase {
                    case .idle:
                        Spacer()
                        ProgressView()
                        Spacer()

                    case .finished:
                        finished

                    case .gap(let kind, let remaining):
                        // The gap fills the screen rather than being squeezed between two Spacers:
                        // the log card was ending up below the fold, so the difficulty tap — the
                        // one thing you're meant to do while catching your breath — was invisible.
                        GapView(
                            guide: guide,
                            kind: kind,
                            remaining: remaining,
                            context: context
                        )
                        .frame(maxHeight: .infinity)

                    default:
                        // Inside a set: no controls, nothing to touch.
                        Spacer()
                        WorkPhaseView(guide: guide)
                        Spacer()
                    }

                    controls(guide)
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 24)
            }
        }
        .onChange(of: guide?.isFinished ?? false) { _, finished in
            // Save the instant it's done. Do not make finishing conditional on the user finding a
            // button — a workout you completed must be in your history even if you just lock the
            // phone and walk away.
            if finished, !session.isComplete {
                WorkoutService.finish(session, context: context)
            }
        }
        .task {
            guard guide == nil else { return }
            let engine = GuidedSession(session: session, context: context)
            engine.onSetCompleted = { id, reps in
                autoLog(setLogID: id, actualReps: reps)
            }
            engine.onSetSkipped = { id in
                // Delete it rather than log a zero: a set you didn't do isn't a set you failed,
                // and a 0-rep set would drag every average and chart down as if you had.
                guard let log = (session.setLogs ?? []).first(where: { $0.id == id }) else { return }
                WorkoutService.delete(log, context: context)
            }
            guide = engine
            // The engine starts, updates and ends the Live Activity itself. It must NOT be driven
            // from here: SwiftUI stops updating a backgrounded view, so a view-driven `.onChange`
            // never fired once the phone was locked — which is exactly when the island is the only
            // thing you can see. The engine's ticker keeps running (the audio session keeps the app
            // alive), so the engine is the only thing that can honestly own this.
            engine.start()
        }
        .onDisappear { guide?.stop() }
        .confirmationDialog(
            "Leave guided mode? Your logged sets are kept — you can finish by hand.",
            isPresented: $confirmExit,
            titleVisibility: .visible
        ) {
            Button("Leave Guided Mode") {
                guide?.stop()
                // Everything's logged — this IS a finished workout, however you leave.
                if guide?.isFinished == true, !session.isComplete {
                    WorkoutService.finish(session, context: context)
                }
                dismiss()
            }
            Button("Keep Going", role: .cancel) {}
        }
        .confirmationDialog(
            "End this set",
            isPresented: $confirmEndSet,
            titleVisibility: .visible
        ) {
            if let guide, guide.completedReps > 0 {
                Button("Log the \(guide.completedReps) rep\(guide.completedReps == 1 ? "" : "s") I did") {
                    guide.endSetEarly()
                }
            }
            Button("Skip — I didn't do this set", role: .destructive) {
                guide?.skipCurrentSet()
            }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text("Logging keeps the reps you got. Skipping removes the set — it won't count as a failed one.")
        }
    }

    /// A set is logged the moment the timer finishes it, with the reps it actually counted.
    /// The user then has the whole gap to correct it — difficulty is the one tap that matters.
    private func autoLog(setLogID: UUID, actualReps: Int) {
        guard let log = (session.setLogs ?? []).first(where: { $0.id == setLogID }) else { return }
        let isTimed = log.exercise?.isTimed ?? false

        // Bailed out before completing a single rep — there's nothing to log. Leave the set
        // pending rather than recording the reps you *meant* to do.
        guard isTimed || actualReps > 0 else { return }

        if !isTimed {
            log.reps = actualReps
        }
        WorkoutService.log(log, context: context)
    }

    private var backdrop: some View {
        LinearGradient(
            colors: [Color(uiColor: .systemBackground), Theme.accent.opacity(0.12)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private func header(_ guide: GuidedSession) -> some View {
        HStack {
            Button {
                confirmExit = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .background(Theme.card, in: .circle)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 1) {
                // Tied to the work left, not the wall clock — so it stops dead when you pause,
                // and a long setup doesn't silently eat your remaining time.
                Text(clock(guide.remainingSeconds))
                    .font(Theme.numeral(16, weight: .bold))
                    .foregroundStyle(guide.isPaused ? .orange : .secondary)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy(duration: 0.3), value: guide.remainingSeconds)
                    .accessibilityIdentifier("guidedRemaining")
                Text("\(guide.completedSetCount)/\(guide.totalSets) sets")
                    .font(Theme.rounded(11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.top, 8)
    }

    private func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private var finished: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.green)
                Text("Workout complete")
                    .font(Theme.rounded(28, weight: .bold))
                Text("Saved to your history. Nice work.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("workoutSavedLabel")

                // The payoff: what you just earned. This is the moment double progression is
                // actually *for* — and without it you'd never know you'd hit it.
                if !levelUps.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader("Next time")
                            ForEach(levelUps, id: \.0.id) { exercise, recommendation in
                                HStack(alignment: .top, spacing: 9) {
                                    Image(systemName: "arrow.up.circle.fill")
                                        .foregroundStyle(.green)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(exercise.name)
                                            .font(Theme.rounded(14, weight: .bold))
                                        Text(recommendation.note)
                                            .font(Theme.rounded(12, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }
                    .accessibilityIdentifier("levelUpCard")
                }

                Button {
                    guide?.stop()
                    dismiss()
                } label: {
                    Label("Done", systemImage: "checkmark")
                }
                .buttonStyle(ProminentButtonStyle())
                .padding(.top, 4)
                .accessibilityIdentifier("guidedDoneButton")
            }
            .padding(.vertical, 8)
        }
    }

    /// Computed once the run is done: the exercises that just earned more load.
    /// Note this reads history *including* this session — the sets are already logged by now.
    private var levelUps: [(Exercise, ProgressionEngine.Recommendation)] {
        guard guide?.isFinished == true else { return [] }
        return ProgressionService.levelUps(after: session, context: context)
    }

    @ViewBuilder
    private func controls(_ guide: GuidedSession) -> some View {
        if !guide.isFinished {
            HStack(spacing: 10) {
                // Pause is available in every phase — mid-rep, mid-switch, mid-rest.
                Button {
                    guide.togglePause()
                } label: {
                    Label(
                        guide.isPaused ? "Resume" : "Pause",
                        systemImage: guide.isPaused ? "play.fill" : "pause.fill"
                    )
                }
                .buttonStyle(SoftButtonStyle(tint: guide.isPaused ? .green : Theme.accent))
                .accessibilityIdentifier("guidedPauseButton")

                if case .gap = guide.phase {
                    Button {
                        guide.extendGap(by: 30)
                    } label: {
                        Label("+30s", systemImage: "plus")
                    }
                    .buttonStyle(SoftButtonStyle(tint: .secondary))
                    .accessibilityIdentifier("guidedExtendButton")

                    Button {
                        guide.skipGap()
                    } label: {
                        Label("Ready", systemImage: "forward.fill")
                    }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityIdentifier("guidedReadyButton")
                } else {
                    // ONE button. Two buttons both meaning "stop" (End Set / Skip) was genuinely
                    // ambiguous — so ask what actually happened instead of making you decode labels.
                    Button {
                        confirmEndSet = true
                    } label: {
                        Label("End Set", systemImage: "stop.fill")
                    }
                    .buttonStyle(SoftButtonStyle(tint: .secondary))
                    .accessibilityIdentifier("guidedEndSetButton")
                }
            }
        }
    }
}
