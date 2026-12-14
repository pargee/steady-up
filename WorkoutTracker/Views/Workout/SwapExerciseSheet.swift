import SwiftData
import SwiftUI

/// Swap an exercise for today. Suggested alternatives come first — those are the fallbacks
/// PROGRAM.md already specifies for missing kit (no bands yet: the face pull becomes a
/// chest-supported rear-delt raise). Anything else in the library is below.
struct SwapExerciseSheet: View {
    let exercise: Exercise
    let session: WorkoutSession
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \Exercise.name) private var library: [Exercise]
    @State private var search = ""

    /// The documented fallbacks for this movement.
    private var suggested: [Exercise] {
        exercise.alternativeSeedIDs.compactMap { seedID in
            library.first { $0.seedID == seedID && !$0.isArchived }
        }
    }

    /// Everything else that trains the same area, so the swap stays honest — swapping a face pull
    /// for a squat is not a swap, it's a different workout.
    private var sameMuscle: [Exercise] {
        let suggestedIDs = Set(suggested.map(\.id))
        return library.filter { candidate in
            candidate.id != exercise.id
                && !candidate.isArchived
                && !candidate.isTimed
                && candidate.volumeGroup == exercise.volumeGroup
                && !suggestedIDs.contains(candidate.id)
        }
    }

    private var searchResults: [Exercise] {
        guard !search.isEmpty else { return [] }
        return library.filter {
            $0.id != exercise.id && !$0.isArchived && $0.name.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if !search.isEmpty {
                    Section("Results") {
                        ForEach(searchResults) { row($0) }
                    }
                } else {
                    if !suggested.isEmpty {
                        Section {
                            ForEach(suggested) { row($0, isSuggested: true) }
                        } header: {
                            Text("Suggested — same job, different kit")
                        } footer: {
                            Text("These are the fallbacks the program already specifies for this movement.")
                        }
                    }

                    if !sameMuscle.isEmpty {
                        Section("Also trains \(exercise.volumeGroup.lowercased())") {
                            ForEach(sameMuscle) { row($0) }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Search the library")
            .navigationTitle("Swap \(exercise.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func row(_ replacement: Exercise, isSuggested: Bool = false) -> some View {
        Button {
            WorkoutService.swapExercise(exercise, to: replacement, in: session, context: context)
            Haptics.logged()
            dismiss()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(replacement.name)
                        .font(Theme.rounded(15, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("\(replacement.loadType.label) · \(replacement.defaultRepRangeLow)–\(replacement.defaultRepRangeHigh) reps")
                        .font(Theme.rounded(12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isSuggested {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(Theme.accent)
                }
            }
            .contentShape(.rect)
        }
        .accessibilityIdentifier("swapTo-\(replacement.seedID ?? replacement.name)")
    }
}
