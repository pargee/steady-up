import SwiftData
import SwiftUI

/// One exercise's story: what the weight has done, what you've earned, and what's next.
struct ExerciseProgressView: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var context

    private var points: [ProgressStats.ExercisePoint] {
        ProgressStats.series(for: exercise, context: context)
    }

    private var records: ProgressStats.PersonalRecords {
        ProgressStats.records(for: exercise, context: context)
    }

    private var recommendation: ProgressionEngine.Recommendation {
        ProgressionService.recommendation(for: exercise, context: context)
    }

    private var unit: String { exercise.loadType.loadUnit }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.gutter) {
                // What to do next comes first — a chart is history, this is the decision.
                Card {
                    RecommendationBanner(recommendation: recommendation)
                }

                if points.count >= 2 {
                    ExerciseWeightChart(points: points, unit: unit)
                } else {
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            SectionHeader("Top set")
                            Text("Log this exercise twice and the trend appears here.")
                                .font(Theme.rounded(13, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                recordsCard

                if !points.isEmpty {
                    historyCard
                }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 32)
        }
        .background(Theme.background)
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var recordsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Personal records")
                HStack(spacing: 10) {
                    StatTile(
                        value: records.heaviestWeight > 0 ? records.heaviestWeight.clean : "—",
                        label: "Heaviest (\(unit))",
                        glyph: "scalemass"
                    )
                    StatTile(
                        value: records.mostReps > 0 ? "\(records.mostReps)" : "—",
                        label: "Most reps",
                        glyph: "repeat"
                    )
                    StatTile(
                        value: records.bestSessionVolume > 0 ? records.bestSessionVolume.compactVolume : "—",
                        label: "Best session",
                        glyph: "chart.bar.fill"
                    )
                }
            }
        }
    }

    /// The numbers behind the chart — the table view that means identity is never colour-alone.
    private var historyCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Every session")
                VStack(spacing: 0) {
                    ForEach(points.reversed()) { point in
                        HStack(spacing: 10) {
                            Text(point.date.formatted(.dateTime.month(.abbreviated).day()))
                                .font(Theme.rounded(12, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 52, alignment: .leading)

                            Text("\(point.topWeight.clean) \(unit) × \(point.repsAtTopWeight)")
                                .font(Theme.rounded(14, weight: .semibold))

                            Spacer(minLength: 0)

                            Text("\(point.volume.compactVolume) lb")
                                .font(Theme.rounded(12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)

                        if point.id != points.first?.id {
                            Divider().overlay(Theme.hairline)
                        }
                    }
                }
            }
        }
    }
}
