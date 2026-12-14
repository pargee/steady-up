import SwiftUI

/// The top card: what today is, how long you want it to be, and the button that starts it.
struct DayHeroCard: View {
    let day: DayTemplate
    @Binding var variant: SessionVariant
    let routine: Routine?
    let isOverridden: Bool
    let isSkipped: Bool
    /// A workout is already in progress — it must be resumed or discarded before starting another.
    var isBlockedByUnfinished: Bool = false
    let onStart: () -> Void
    let onSkip: () -> Void
    let onUnskip: () -> Void
    let onResetOverride: () -> Void

    /// Splits "Upper A — horizontal push/pull" into a headline and a subtitle.
    private var title: String {
        day.focusLabel.components(separatedBy: " — ").first ?? day.focusLabel
    }

    /// "horizontal push/pull" reads as a typo next to a Title Case headline — sentence-case it.
    private var subtitle: String? {
        let parts = day.focusLabel.components(separatedBy: " — ")
        guard parts.count > 1 else { return nil }
        return parts.dropFirst().joined(separator: " — ").sentenceCased
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                header

                if day.isRestDay {
                    restState
                } else if isSkipped {
                    skippedState
                } else {
                    VariantToggle(variant: $variant, day: day)

                    Button(action: onStart) {
                        Label("Start Workout", systemImage: "play.fill")
                    }
                    .buttonStyle(ProminentButtonStyle())
                    .disabled((routine?.isEmpty ?? true) || isBlockedByUnfinished)
                    .opacity(isBlockedByUnfinished ? 0.5 : 1)
                    .accessibilityIdentifier("startWorkoutButton")

                    if isBlockedByUnfinished {
                        Text("Finish or discard the workout in progress first.")
                            .font(Theme.rounded(12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }

                    if day.isBonus && !isOverridden {
                        Button("Skip Today", action: onSkip)
                            .buttonStyle(SoftButtonStyle(tint: .secondary))
                    }
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Pill(
                    text: isOverridden ? "You picked this" : "Today's workout",
                    systemImage: isOverridden ? "hand.tap.fill" : "calendar",
                    tint: Theme.accent
                )
                if day.isBonus {
                    Pill(text: "Bonus · skippable", systemImage: "sparkles", tint: .orange)
                }
                Spacer()
            }

            Text(title)
                .font(Theme.rounded(30, weight: .bold))
                .lineLimit(2)
                .minimumScaleFactor(0.7)

            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if isOverridden {
                Button(action: onResetOverride) {
                    Label("Back to today's workout", systemImage: "arrow.uturn.backward")
                        .font(Theme.rounded(12, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .padding(.top, 2)
            }
        }
    }

    private var restState: some View {
        HStack(spacing: 12) {
            Image(systemName: "moon.zzz.fill")
                .font(.title2)
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Rest day").font(Theme.rounded(17, weight: .bold))
                Text("Nothing scheduled. Recover — that's where the growth happens.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.well, in: .rect(cornerRadius: Theme.controlRadius))
    }

    private var skippedState: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Skipped").font(Theme.rounded(17, weight: .bold))
                    Text("Bonus day — your week is still complete.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Button("Train Anyway", action: onUnskip)
                .buttonStyle(SoftButtonStyle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Full / Express — a custom segmented control with a sliding pill.
///
/// Shows the *computed* length of each variant for this specific day, not a nominal "~30 min".
/// Slow tempo on 21 working sets costs what it costs; the app shouldn't pretend otherwise.
struct VariantToggle: View {
    @Binding var variant: SessionVariant
    /// Optional: without it the toggle falls back to the nominal labels (used in the Routines tab).
    var day: DayTemplate?
    @Namespace private var namespace

    /// A range, not a single number: sets prefill at the bottom of the rep range, but double
    /// progression means you climb toward the top — where every set is ~50% longer. Showing only
    /// the floor would under-promise by ten minutes.
    private func subtitle(for option: SessionVariant) -> String {
        guard let routine = day?.routine(for: option), !routine.isEmpty else {
            return option.subtitle
        }
        let low = Int((Double(GuidedSession.estimatedSeconds(for: routine)) / 60).rounded())
        let high = Int((Double(GuidedSession.estimatedSeconds(for: routine, atTopOfRange: true)) / 60).rounded())
        return high > low ? "\(low)–\(high) min" : "~\(low) min"
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SessionVariant.allCases, id: \.self) { option in
                Button {
                    withAnimation(.spring(duration: 0.3)) { variant = option }
                    Haptics.tick()
                } label: {
                    VStack(spacing: 1) {
                        Text(option.label)
                            .font(Theme.rounded(15, weight: .bold))
                        Text(subtitle(for: option))
                            .font(Theme.rounded(11, weight: .medium))
                            .opacity(0.75)
                    }
                    .foregroundStyle(variant == option ? .white : Color.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background {
                        if variant == option {
                            RoundedRectangle(cornerRadius: Theme.controlRadius - 2)
                                .fill(Theme.accentGradient)
                                .matchedGeometryEffect(id: "variant", in: namespace)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("variant-\(option.rawValue)")
            }
        }
        .padding(4)
        .background(Theme.well, in: .rect(cornerRadius: Theme.controlRadius))
    }
}
