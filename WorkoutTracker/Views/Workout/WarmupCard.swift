import SwiftUI

/// The warm-up is the same every lifting day, so it's a **reference, not a gate**: collapsed by
/// default, sitting below the start button, and once you say you've done it, it stops asking for
/// the rest of the day. Most of the time you warmed up before you ever picked the phone up.
struct WarmupCard: View {
    /// Warmed up for THIS session. It used to be stored per calendar day, which meant a second
    /// workout on the same afternoon opened claiming you'd already warmed up — for a warm-up you
    /// hadn't done. A warm-up belongs to a workout, not to a date.
    @Bindable var session: WorkoutSession
    @Environment(\.modelContext) private var context

    @State private var expanded = false
    @State private var done: Set<String> = []

    private var steps: [SeedData.SeedWarmupStep] { WarmupProvider.steps }

    var body: some View {
        if steps.isEmpty {
            EmptyView()
        } else if session.warmupDone {
            doneStrip
        } else {
            card
        }
    }

    /// Once it's done it shrinks to a single quiet line.
    private var doneStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(.green)
            Text("Warm-up done")
                .font(Theme.rounded(13, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Undo") {
                withAnimation(.snappy(duration: 0.25)) { markNotDone() }
            }
            .font(Theme.rounded(12, weight: .semibold))
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .accessibilityIdentifier("warmupUndoButton")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.card, in: .rect(cornerRadius: Theme.controlRadius))
    }

    private var card: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Button {
                        withAnimation(.snappy(duration: 0.25)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "figure.cooldown")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Warm-up")
                                    .font(Theme.rounded(15, weight: .bold))
                                Text("~3–4 min · optional")
                                    .font(Theme.rounded(11, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)

                    // The escape hatch: you almost certainly warmed up already.
                    Button("Already Done") {
                        withAnimation(.snappy(duration: 0.25)) { markDone() }
                    }
                    .font(Theme.rounded(12, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                    .accessibilityIdentifier("warmupAlreadyDoneButton")
                }

                if expanded {
                    VStack(spacing: 6) {
                        ForEach(steps) { step in
                            WarmupStepRow(
                                step: step,
                                isDone: done.contains(step.id),
                                onToggle: {
                                    withAnimation(.snappy(duration: 0.2)) {
                                        if done.contains(step.id) { done.remove(step.id) } else { done.insert(step.id) }
                                    }
                                    Haptics.tick()
                                }
                            )
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private func markDone() {
        session.warmupDone = true
        session.updatedAt = Date()
        try? context.save()
    }

    private func markNotDone() {
        session.warmupDone = false
        session.updatedAt = Date()
        try? context.save()
    }
}

private struct WarmupStepRow: View {
    let step: SeedData.SeedWarmupStep
    let isDone: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 10) {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(isDone ? Color.green : Color.secondary.opacity(0.5))

                VStack(alignment: .leading, spacing: 1) {
                    Text(WarmupProvider.title(for: step))
                        .font(Theme.rounded(13, weight: .semibold))
                        .strikethrough(isDone, color: .secondary)
                        .foregroundStyle(isDone ? .secondary : .primary)
                        .multilineTextAlignment(.leading)
                    Text(step.detail)
                        .font(Theme.rounded(11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(Theme.well, in: .rect(cornerRadius: Theme.controlRadius - 2))
        }
        .buttonStyle(.plain)
    }
}

/// Loads the warm-up block from the bundle once.
enum WarmupProvider {
    static let steps: [SeedData.SeedWarmupStep] = {
        (try? SeedData.load())?.warmup?.steps ?? []
    }()

    /// Some steps name an exercise from the library by id instead of spelling out a title.
    private static let names: [String: String] = {
        guard let seed = try? SeedData.load() else { return [:] }
        return Dictionary(uniqueKeysWithValues: seed.exercises.map { ($0.id, $0.name) })
    }()

    static func title(for step: SeedData.SeedWarmupStep) -> String {
        if let name = step.name { return name }
        if let id = step.exerciseId { return names[id] ?? id }
        return "Step"
    }
}
