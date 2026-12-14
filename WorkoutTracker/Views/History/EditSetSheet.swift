import SwiftData
import SwiftUI

/// Fix a set after the fact — you misread the dumbbell, you fat-fingered the reps, you logged a set
/// you didn't actually do.
///
/// This is a real correction, not a cosmetic one: everything the engine recommends next is derived
/// from these numbers, so saving re-runs progression over the exercise's whole history. A log you
/// can't correct is a log you stop trusting.
struct EditSetSheet: View {
    let setLog: SetLog
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @State private var weight: Double = 0
    @State private var loadValue: Double = 1
    @State private var reps: Int = 0
    @State private var seconds: Int = 30
    @State private var difficulty: Difficulty = .moderate
    @State private var tempoHeld: Bool = true
    @State private var confirmingDelete = false

    private var exercise: Exercise? { setLog.exercise }
    private var loadType: LoadType { exercise?.loadType ?? .dumbbell }
    private var isTimed: Bool { exercise?.isTimed ?? false }
    private var isBand: Bool { loadType == .band }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.gutter) {
                    Card {
                        VStack(alignment: .leading, spacing: 14) {
                            fieldLabel(isTimed ? "Hold" : "Load")

                            if isBand {
                                BigStepper(
                                    value: loadValue,
                                    unit: "level",
                                    step: 1,
                                    range: 1...10,
                                    idPrefix: "edit-load",
                                    onChange: { loadValue = $0 }
                                )
                            } else if !isTimed {
                                BigStepper(
                                    value: weight,
                                    unit: loadType.loadUnit,
                                    step: loadType.increment,
                                    range: 0...300,
                                    idPrefix: "edit-weight",
                                    onChange: { weight = $0 }
                                )
                            }

                            if isTimed {
                                BigStepper(
                                    value: Double(seconds),
                                    unit: "sec",
                                    step: 5,
                                    range: 0...600,
                                    idPrefix: "edit-seconds",
                                    onChange: { seconds = Int($0) }
                                )
                            } else {
                                fieldLabel("Reps")
                                BigStepper(
                                    value: Double(reps),
                                    unit: "reps",
                                    step: 1,
                                    range: 0...100,
                                    idPrefix: "edit-reps",
                                    onChange: { reps = Int($0) }
                                )
                            }
                        }
                    }

                    Card {
                        VStack(alignment: .leading, spacing: 12) {
                            fieldLabel("How hard was it?")
                            DifficultyPicker(difficulty: $difficulty, idPrefix: "edit-difficulty")

                            Divider()

                            Toggle(isOn: $tempoHeld) {
                                Text(tempoHeld
                                     ? "Cadence survived — these reps count"
                                     : "Form broke or you rushed — doesn't count")
                                    .font(Theme.rounded(13, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            .tint(Theme.accent)
                            .accessibilityIdentifier("edit-tempo-held")
                        }
                    }

                    Button {
                        confirmingDelete = true
                    } label: {
                        Label("Delete this set", systemImage: "trash")
                            .font(Theme.rounded(15, weight: .semibold))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("delete-set")
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 32)
            }
            .background(Theme.background)
            .navigationTitle(exercise?.name ?? "Set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("save-set-edit")
                }
            }
            .confirmationDialog(
                "Delete set \(setLog.setIndex)?",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete set", role: .destructive) {
                    HistoryEditor.delete(setLog, context: context)
                    dismiss()
                }
            } message: {
                Text("Your next recommendation for this exercise will be recalculated without it.")
            }
        }
        .onAppear(perform: load)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(Theme.rounded(13, weight: .bold))
            .foregroundStyle(.secondary)
    }

    private func load() {
        weight = setLog.weight
        loadValue = setLog.loadValue ?? 1
        reps = setLog.reps
        seconds = setLog.durationSeconds ?? 30
        difficulty = setLog.difficulty
        tempoHeld = setLog.tempoHeld
    }

    private func save() {
        HistoryEditor.update(
            setLog,
            weight: isBand ? setLog.weight : weight,
            loadValue: isBand ? loadValue : setLog.loadValue,
            reps: isTimed ? setLog.reps : reps,
            durationSeconds: isTimed ? seconds : setLog.durationSeconds,
            difficulty: difficulty,
            tempoHeld: tempoHeld,
            context: context
        )
        Haptics.logged()
        dismiss()
    }
}
