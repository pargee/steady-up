import SwiftData
import SwiftUI

/// What you're about to do, in order — supersets grouped so the pairing is obvious.
struct RoutinePreviewCard: View {
    let routine: Routine

    private var setCount: Int {
        routine.orderedExercises.reduce(0) { $0 + $1.targetSets }
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "The plan") {
                    Text("\(routine.orderedExercises.count) exercises · \(setCount) sets")
                        .font(Theme.rounded(12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 0) {
                    ForEach(Array(routine.orderedExercises.enumerated()), id: \.element.id) { index, planned in
                        PlannedExerciseRow(planned: planned, index: index + 1)
                        if index < routine.orderedExercises.count - 1 {
                            Divider().overlay(Theme.hairline)
                        }
                    }
                }
            }
        }
    }
}

struct PlannedExerciseRow: View {
    let planned: RoutineExercise
    let index: Int

    var body: some View {
        HStack(spacing: 12) {
            Text("\(index)")
                .font(Theme.numeral(13, weight: .heavy))
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 3) {
                Text(planned.displayName)
                    .font(Theme.rounded(15, weight: .semibold))
                HStack(spacing: 5) {
                    Text(planned.prescription)
                        .font(Theme.rounded(12, weight: .medium))
                        .foregroundStyle(.secondary)
                    if !planned.tempo.isUnspecified {
                        Pill(text: planned.tempo.display, systemImage: "metronome")
                    }
                    if let group = planned.supersetGroup {
                        Pill(text: "Superset \(group)", tint: Theme.supersetTint(group), filled: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
    }
}

/// Offers back a session that was started but never finished.
///
/// Takes plain values, never the model. If it held the `WorkoutSession`, Observation would
/// re-render this card the instant the session is deleted — and reading *any* property of a
/// deleted SwiftData model traps. (`isDeleted` is no defence: cascade-deleted children come back
/// `false` and still trap on access.) Primitives make that whole class of crash impossible.
struct ResumeSessionCard: View {
    let title: String
    let loggedCount: Int
    let onResume: () -> Void
    let onDiscard: () -> Void

    @State private var confirmDiscard = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "pause.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Workout in progress")
                            .font(Theme.rounded(16, weight: .bold))
                        Text("\(title) · \(loggedCount) set\(loggedCount == 1 ? "" : "s") logged")
                            .font(Theme.rounded(12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    Button("Resume", action: onResume)
                        .buttonStyle(SoftButtonStyle())
                        .accessibilityIdentifier("resumeSessionButton")
                    Button("Discard") { confirmDiscard = true }
                        .buttonStyle(SoftButtonStyle(tint: .red))
                        .accessibilityIdentifier("discardSessionButton")
                }
            }
        }
        .confirmationDialog(
            "Discard this workout? \(loggedCount) logged set\(loggedCount == 1 ? "" : "s") will be lost.",
            isPresented: $confirmDiscard,
            titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive, action: onDiscard)
                .accessibilityIdentifier("confirmDiscardSessionButton")
            Button("Keep It", role: .cancel) {}
        }
    }
}

/// You already did today's workout. Say so, plainly — the app used to just offer Start Workout
/// again, which left you unsure whether the session you'd finished had actually been recorded.
struct DayCompleteCard: View {
    let session: WorkoutSession
    let onLogAnother: () -> Void

    private var title: String {
        session.focusLabel.components(separatedBy: " — ").first ?? session.routineName
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(title) — done")
                            .font(Theme.rounded(20, weight: .bold))
                        Text("Logged and in your history.")
                            .font(Theme.rounded(12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 10) {
                    StatTile(value: "\(session.completedSetCount)", label: "Sets", glyph: "list.bullet")
                    StatTile(
                        value: session.durationSeconds.map { "\($0 / 60)" } ?? "—",
                        label: "Minutes",
                        glyph: "clock"
                    )
                    StatTile(value: session.totalVolume.compactVolume, label: "Volume (lb)", glyph: "scalemass")
                }

                // The escape hatch: something went wrong, or you're genuinely training twice.
                Button("Log Another Workout", action: onLogAnother)
                    .buttonStyle(SoftButtonStyle(tint: .secondary))
                    .accessibilityIdentifier("logAnotherButton")
            }
        }
        .accessibilityIdentifier("dayCompleteCard")
    }
}

/// Today is a rest day. Not a dead end — rest is part of the plan — but you can still train if you
/// want to, so it offers the workout list rather than just a shrug.
struct RestDayCard: View {
    let onChooseWorkout: () -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "moon.zzz.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rest day")
                            .font(Theme.rounded(20, weight: .bold))
                        Text("Recovery is where the growth lands. Nothing scheduled today.")
                            .font(Theme.rounded(12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                Button("Train anyway", action: onChooseWorkout)
                    .buttonStyle(SoftButtonStyle(tint: .secondary))
                    .accessibilityIdentifier("trainAnywayButton")
            }
        }
        .accessibilityIdentifier("restDayCard")
    }
}

/// Several lifts stalling at once usually means recovery, not strength. Says so — and doesn't
/// force anything: there's no calendar deload in this program, only a suggestion you can ignore.
struct DeloadCard: View {
    let suggestion: ProgressionEngine.DeloadSuggestion
    let onDismiss: () -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "battery.25")
                        .font(.title3)
                        .foregroundStyle(.orange)
                    Text("Consider a light week")
                        .font(Theme.rounded(16, weight: .bold))
                    Spacer(minLength: 0)
                }

                Text(suggestion.note)
                    .font(Theme.rounded(12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(suggestion.stalledExercises.joined(separator: " · "))
                    .font(Theme.rounded(11, weight: .semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Got It", action: onDismiss)
                    .buttonStyle(SoftButtonStyle(tint: .secondary))
            }
        }
        .accessibilityIdentifier("deloadCard")
    }
}

/// Volume at a glance for the current week.
struct WeekStatsCard: View {
    let sessions: [WorkoutSession]

    private var weekSessions: [WorkoutSession] {
        let calendar = Calendar.current
        guard let weekStart = calendar.dateInterval(of: .weekOfYear, for: Date())?.start else { return [] }
        return sessions.filter { $0.date >= weekStart }
    }

    private var setCount: Int {
        weekSessions.reduce(0) { $0 + $1.completedSetCount }
    }

    private var volume: Double {
        weekSessions.reduce(0) { $0 + $1.totalVolume }
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("This week")
                HStack(spacing: 10) {
                    StatTile(value: "\(weekSessions.count)", label: "Sessions", glyph: "figure.strengthtraining.traditional")
                    StatTile(value: "\(setCount)", label: "Sets", glyph: "list.bullet")
                    StatTile(value: volume.compactVolume, label: "Volume (lb)", glyph: "scalemass")
                }
            }
        }
    }
}

struct StatTile: View {
    let value: String
    let label: String
    let glyph: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: glyph)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(value)
                .font(Theme.numeral(22))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(Theme.rounded(11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.well, in: .rect(cornerRadius: Theme.controlRadius))
    }
}

struct RecentSessionsCard: View {
    let sessions: [WorkoutSession]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Recent")

                if sessions.isEmpty {
                    Text("No sessions yet. Your first one starts above.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                            NavigationLink {
                                SessionDetailView(session: session)
                            } label: {
                                SessionRow(session: session)
                            }
                            .buttonStyle(.plain)
                            if index < sessions.count - 1 {
                                Divider().overlay(Theme.hairline)
                            }
                        }
                    }
                }
            }
        }
    }
}

extension Double {
    /// 12,450 → "12.4k" so a stat tile never truncates.
    var compactVolume: String {
        if self >= 10_000 { return String(format: "%.1fk", self / 1000) }
        return Int(self).formatted()
    }
}
