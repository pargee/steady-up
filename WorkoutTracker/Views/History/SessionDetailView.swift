import SwiftData
import SwiftUI

/// A completed session: every set, grouped by exercise.
struct SessionDetailView: View {
    let session: WorkoutSession
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var editing: SetLog?
    @State private var confirmingSessionDelete = false

    private var groups: [(exercise: Exercise, sets: [SetLog])] {
        session.exercisesPerformed.map { exercise in
            let sets = session.completedSets
                .filter { $0.exercise?.id == exercise.id }
                .sorted { $0.setIndex < $1.setIndex }
            return (exercise, sets)
        }
    }

    private var workingVolume: Double { session.totalVolume }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.gutter) {
                summary

                ForEach(groups, id: \.exercise.id) { group in
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(group.exercise.name)
                                .font(Theme.rounded(17, weight: .bold))

                            VStack(spacing: 6) {
                                ForEach(group.sets) { set in
                                    Button { editing = set } label: {
                                        LoggedSetRow(set: set)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("logged-set-\(group.exercise.name)-\(set.setIndex)")
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 32)
        }
        .background(Theme.background)
        .navigationTitle(session.date.formatted(.dateTime.weekday(.abbreviated).month().day()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) {
                        confirmingSessionDelete = true
                    } label: {
                        Label("Delete workout", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityIdentifier("session-menu")
            }
        }
        .sheet(item: $editing) { setLog in
            EditSetSheet(setLog: setLog)
        }
        .confirmationDialog(
            "Delete this workout?",
            isPresented: $confirmingSessionDelete,
            titleVisibility: .visible
        ) {
            Button("Delete workout", role: .destructive) {
                // Leave the screen first: deleting the session invalidates the model this view is
                // built from, and reading any property of a deleted SwiftData model traps.
                dismiss()
                let doomed = session
                DispatchQueue.main.async {
                    HistoryEditor.delete(session: doomed, context: context)
                }
            }
        } message: {
            Text("Every set in it is removed and your recommendations are recalculated.")
        }
    }

    private var summary: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text((session.focusLabel.isEmpty ? session.routineName : session.focusLabel).sentenceCasedFocus)
                        .font(Theme.rounded(20, weight: .bold))
                    Text(session.date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    StatTile(value: "\(session.completedSetCount)", label: "Sets", glyph: "list.bullet")
                    StatTile(
                        value: session.durationSeconds.map { "\($0 / 60)" } ?? "—",
                        label: "Minutes",
                        glyph: "clock"
                    )
                    StatTile(value: workingVolume.compactVolume, label: "Volume (lb)", glyph: "scalemass")
                }

                if let energy = session.activeEnergy, energy > 0 {
                    EnergyRow(
                        kcal: energy,
                        isEstimated: session.energyIsEstimated,
                        avgHR: session.avgHR
                    )
                }

                if let notes = session.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                // What the engine was telling you at the time — the light-week call, most often.
                // Kept with the session so it still makes sense to you months from now.
                if let coachNote = session.coachNote, !coachNote.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lightbulb.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                        Text(coachNote)
                            .font(Theme.rounded(13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.10), in: .rect(cornerRadius: Theme.controlRadius))
                    .accessibilityIdentifier("session-coach-note")
                }

                Text("Tap any set to correct it.")
                    .font(Theme.rounded(12, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// Energy, and how much to trust it.
///
/// A MET model knows your bodyweight and the clock. It does not know how hard you worked, so it
/// can't tell a grinding set of 12 from an easy one — which is exactly what a heart rate would show.
/// So the number never appears without its provenance.
struct EnergyRow: View {
    let kcal: Double
    let isEstimated: Bool
    let avgHR: Double?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "flame.fill")
                .font(.system(size: 13))
                .foregroundStyle(.orange)

            Text("\(Int(kcal.rounded())) kcal")
                .font(Theme.numeral(15, weight: .bold))

            Spacer(minLength: 0)

            if let avgHR, avgHR > 0 {
                Label("\(Int(avgHR)) bpm avg", systemImage: "heart.fill")
                    .font(Theme.rounded(11, weight: .semibold))
                    .foregroundStyle(.pink)
            } else if isEstimated {
                Text("Estimated · no heart rate")
                    .font(Theme.rounded(11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.well, in: .capsule)
                    .accessibilityIdentifier("energy-estimated-tag")
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.08), in: .rect(cornerRadius: Theme.controlRadius))
    }
}

struct LoggedSetRow: View {
    let set: SetLog

    var body: some View {
        HStack(spacing: 10) {
            Text("\(set.setIndex)")
                .font(Theme.numeral(12, weight: .heavy))
                .foregroundStyle(.secondary)
                .frame(width: 18)

            Text(set.summary)
                .font(Theme.rounded(14, weight: .semibold))

            Spacer(minLength: 0)

            if set.isCalibration {
                Pill(text: "Calibration", tint: .secondary)
            }
            if set.isAccessory {
                Pill(text: "Finisher", tint: .orange)
            }
            if !set.tempoHeld {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
            if let tempo = set.tempoActual, !tempo.isUnspecified {
                Text(tempo.display)
                    .font(Theme.numeral(11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            Image(systemName: set.difficulty.glyph)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(set.difficulty.tint)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(Theme.well, in: .rect(cornerRadius: Theme.controlRadius - 2))
    }
}
