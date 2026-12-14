import SwiftData
import SwiftUI

/// Two exercises you perform back to back. Drawing them inside one container makes the pairing
/// obvious at a glance — a "Superset A" pill on two cards a screen apart does not.
struct SupersetBlock: View {
    let label: String
    let groups: [ExerciseGroup]
    let session: WorkoutSession

    private var isComplete: Bool { groups.allSatisfy(\.isComplete) }

    /// Each superset owns a colour, so two blocks on one screen are told apart at a glance rather
    /// than by reading the letter.
    private var tint: Color { Theme.supersetTint(label) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 11, weight: .bold))
                Text("Superset \(label)")
                    .font(Theme.rounded(12, weight: .bold))
                    .kerning(0.5)
                Text("· back to back, rest after")
                    .font(Theme.rounded(11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if isComplete {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 4)

            ForEach(groups) { group in
                ExerciseLogCard(group: group, session: session)
            }
        }
        .padding(10)
        .background(tint.opacity(0.06), in: .rect(cornerRadius: Theme.cardRadius + 6))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius + 6)
                .strokeBorder(tint.opacity(0.22), lineWidth: 1)
        )
    }
}
