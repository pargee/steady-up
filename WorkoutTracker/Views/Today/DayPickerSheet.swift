import SwiftUI

/// Pick which workout to do — not which day it is.
///
/// The workouts are two rotations: your core split and the optional bonus sessions. This lists them
/// in order, with the one the rotation is *on* badged "Next up". Picking any other is a one-off —
/// it's what you do today, logged for today, but it doesn't move your place in the program.
struct DayPickerSheet: View {
    let schedule: WeeklySchedule?
    /// The workout the rotation currently recommends — badged, and the thing a pick is measured
    /// against (picking it clears the override; picking anything else sets a one-off).
    let recommendedID: UUID?
    @Binding var selection: UUID?
    @Environment(\.dismiss) private var dismiss

    private var workouts: [DayTemplate] { schedule?.workoutRotation ?? [] }
    private var bonuses: [DayTemplate] { schedule?.bonusRotation ?? [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    section("Workouts", days: workouts)
                    if !bonuses.isEmpty {
                        section("Bonus", days: bonuses)
                    }
                }
                .padding(Theme.gutter)
            }
            .background(Theme.background)
            .navigationTitle("Choose a workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func section(_ title: String, days: [DayTemplate]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(Theme.rounded(12, weight: .heavy))
                .kerning(0.5)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            ForEach(days) { day in
                Button {
                    // Picking the recommended workout is not an override — it's just "yes, that one".
                    withAnimation { selection = (day.id == recommendedID) ? nil : day.id }
                    Haptics.tick()
                    dismiss()
                } label: {
                    DayPickerRow(
                        day: day,
                        isSelected: day.id == (selection ?? recommendedID),
                        isRecommended: day.id == recommendedID
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("workout-\(day.weekday.shortName.lowercased())")
            }
        }
    }
}

private struct DayPickerRow: View {
    let day: DayTemplate
    let isSelected: Bool
    let isRecommended: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isSelected ? .white : Theme.accent)
                .frame(width: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(day.focusLabel.sentenceCasedFocus)
                    .font(Theme.rounded(15, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .multilineTextAlignment(.leading)

                if isRecommended {
                    Text("Next up")
                        .font(Theme.rounded(11, weight: .bold))
                        .foregroundStyle(isSelected ? .white : Theme.accent)
                }
            }

            Spacer(minLength: 0)

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.white)
            }
        }
        .padding(14)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.accentGradient)
            } else {
                RoundedRectangle(cornerRadius: Theme.cardRadius).fill(Theme.card)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius)
                .strokeBorder(Theme.hairline, lineWidth: isSelected ? 0 : 0.5)
        )
    }
}
