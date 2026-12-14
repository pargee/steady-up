import SwiftData
import SwiftUI

/// The week, as routines. Read-only for now — the routine editor lands with Phase 2's settings.
struct RoutinesView: View {
    @Query private var schedules: [WeeklySchedule]
    @State private var variant: SessionVariant = .full

    private var schedule: WeeklySchedule? { schedules.first(where: \.isActive) ?? schedules.first }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.gutter) {
                    VariantToggle(variant: $variant)

                    ForEach(schedule?.orderedDays ?? []) { day in
                        if let routine = day.routine(for: variant), !routine.isEmpty {
                            NavigationLink {
                                RoutineDetailView(day: day, routine: routine)
                            } label: {
                                RoutineSummaryCard(day: day, routine: routine)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 32)
            }
            .background(Theme.background)
            .navigationTitle("Routines")
        }
    }
}

struct RoutineSummaryCard: View {
    let day: DayTemplate
    let routine: Routine

    private var setCount: Int {
        routine.orderedExercises.reduce(0) { $0 + $1.targetSets }
    }

    private var estimate: String {
        let low = Int((Double(GuidedSession.estimatedSeconds(for: routine)) / 60).rounded())
        let high = Int((Double(GuidedSession.estimatedSeconds(for: routine, atTopOfRange: true)) / 60).rounded())
        return high > low ? "\(low)–\(high) min" : "~\(low) min"
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Pill(text: day.weekday.shortName.uppercased(), tint: Theme.accent, filled: true)
                    if day.isBonus {
                        Pill(text: "Bonus", systemImage: "sparkles", tint: .orange)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.tertiary)
                }

                Text(day.focusLabel.sentenceCasedFocus)
                    .font(Theme.rounded(17, weight: .bold))
                    .multilineTextAlignment(.leading)

                // The computed length, not the nominal one — this card used to imply ~30 min for a
                // session that actually runs the better part of an hour.
                Text("\(routine.orderedExercises.count) exercises · \(setCount) sets · \(estimate)")
                    .font(Theme.rounded(12, weight: .medium))
                    .foregroundStyle(.secondary)

                // A compact preview of the movements, so the card says something at a glance.
                Text(routine.orderedExercises.map(\.displayName).joined(separator: " · "))
                    .font(Theme.rounded(12, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
    }
}

struct RoutineDetailView: View {
    let day: DayTemplate
    let routine: Routine

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.gutter) {
                ForEach(Array(routine.orderedExercises.enumerated()), id: \.element.id) { index, planned in
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text("\(index + 1)")
                                    .font(Theme.numeral(13, weight: .heavy))
                                    .foregroundStyle(.secondary)
                                Text(planned.displayName)
                                    .font(Theme.rounded(17, weight: .bold))
                                Spacer(minLength: 0)
                            }

                            HStack(spacing: 5) {
                                Pill(text: planned.prescription, tint: Theme.accent)
                                if !planned.tempo.isUnspecified {
                                    Pill(text: planned.tempo.display, systemImage: "metronome")
                                }
                                if let group = planned.supersetGroup {
                                    Pill(text: "Superset \(group)", tint: Theme.supersetTint(group), filled: true)
                                }
                            }

                            if let exercise = planned.exercise {
                                HStack(spacing: 5) {
                                    Pill(text: exercise.muscleGroupLabel, tint: .secondary)
                                    Pill(text: exercise.loadType.label, tint: .secondary)
                                    if exercise.isUnilateral {
                                        Pill(text: "Per side", tint: .secondary)
                                    }
                                }

                                if !exercise.formCues.isEmpty {
                                    VStack(alignment: .leading, spacing: 4) {
                                        ForEach(exercise.formCues, id: \.self) { cue in
                                            Label(cue, systemImage: "checkmark")
                                                .font(.footnote)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.top, 2)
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
        .navigationTitle(day.weekday.shortName + " · " + routine.variant.label)
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    RoutinesView().modelContainer(.preview)
}
