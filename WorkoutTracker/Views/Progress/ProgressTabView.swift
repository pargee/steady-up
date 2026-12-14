import SwiftData
import SwiftUI

struct ProgressTabView: View {
    @Environment(\.modelContext) private var context
    /// Re-derive whenever a session lands, rather than caching stats that would go stale.
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]

    private var completed: [WorkoutSession] { sessions.filter { !$0.isDeleted && $0.isComplete } }
    private var weeks: [ProgressStats.WeekVolume] { ProgressStats.weeklyVolume(context: context) }
    private var muscles: [ProgressStats.MuscleVolume] { ProgressStats.muscleVolume(context: context) }
    private var exercises: [Exercise] { ProgressStats.trainedExercises(context: context) }

    var body: some View {
        NavigationStack {
            Group {
                if completed.isEmpty {
                    ContentUnavailableView(
                        "Nothing to show yet",
                        systemImage: "chart.line.uptrend.xyaxis",
                        description: Text("Finish a workout and your trends start here.")
                    )
                } else {
                    ScrollView {
                        VStack(spacing: Theme.gutter) {
                            WeeklyVolumeChart(weeks: weeks)

                            if !muscles.isEmpty {
                                MuscleVolumeChart(muscles: muscles)
                            }

                            ExercisePickerCard(exercises: exercises)
                        }
                        .padding(.horizontal, Theme.gutter)
                        .padding(.bottom, 32)
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle("Progress")
        }
    }
}

/// The list of things you've actually trained — the way into each exercise's own trend.
struct ExercisePickerCard: View {
    let exercises: [Exercise]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("By exercise")

                VStack(spacing: 0) {
                    ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                        NavigationLink {
                            ExerciseProgressView(exercise: exercise)
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(exercise.name)
                                        .font(Theme.rounded(15, weight: .semibold))
                                    Text(exercise.muscleGroupLabel)
                                        .font(Theme.rounded(12, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 10)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)

                        if index < exercises.count - 1 {
                            Divider().overlay(Theme.hairline)
                        }
                    }
                }
            }
        }
    }
}

#Preview {
    ProgressTabView().modelContainer(.preview)
}
