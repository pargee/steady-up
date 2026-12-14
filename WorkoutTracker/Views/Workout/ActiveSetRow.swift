import SwiftData
import SwiftUI

/// The expanded set you're working on: load, reps (or seconds), difficulty, the tempo gate,
/// and one big button to log it.
struct ActiveSetRow: View {
    @Bindable var set: SetLog
    let exercise: Exercise
    let onLog: () -> Void

    @Environment(\.modelContext) private var context
    @State private var showingTempoEditor = false

    private var loadType: LoadType { exercise.loadType }
    private var isTimed: Bool { exercise.isTimed }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                SetIndexBadge(index: set.setIndex, isComplete: set.isCompleted)
                Text("Set \(set.setIndex)")
                    .font(Theme.rounded(15, weight: .bold))
                if set.isCalibration {
                    Pill(text: "Calibration", systemImage: "target", tint: .secondary)
                }
                if set.isAccessory {
                    Pill(text: "Finisher", systemImage: "flame", tint: .orange)
                }
                Spacer(minLength: 0)
                tempoButton
            }

            steppers

            DifficultyPicker(difficulty: Binding(
                get: { set.difficulty },
                set: { set.difficulty = $0; set.updatedAt = Date(); Haptics.tick() }
            ))

            TempoHeldToggle(held: Binding(
                get: { set.tempoHeld },
                set: { set.tempoHeld = $0; set.updatedAt = Date(); Haptics.tick() }
            ))

            Button(action: onLog) {
                Label(
                    set.isCompleted ? "Update Set" : "Log Set",
                    systemImage: set.isCompleted ? "checkmark.circle.fill" : "checkmark"
                )
            }
            .buttonStyle(ProminentButtonStyle(
                tint: set.isCompleted
                    ? LinearGradient(colors: [.green, .green.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    : Theme.accentGradient
            ))
        }
        .padding(12)
        .background(Theme.well, in: .rect(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1)
        )
        .sheet(isPresented: $showingTempoEditor) {
            TempoEditorSheet(setLog: set)
                .presentationDetents([.height(430)])
        }
    }

    private var tempoButton: some View {
        Button {
            showingTempoEditor = true
        } label: {
            Pill(
                text: (set.tempoActual ?? exercise.defaultTempo).display,
                systemImage: "metronome",
                tint: Theme.accent
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var steppers: some View {
        HStack(spacing: 10) {
            if loadType.tracksWeight {
                if loadType == .band {
                    // Bands step by resistance level, not pounds.
                    BigStepper(
                        value: set.loadValue ?? 1,
                        unit: "level",
                        step: 1,
                        range: 1...10,
                        onChange: { set.loadValue = $0; set.updatedAt = Date() }
                    )
                } else {
                    BigStepper(
                        value: set.weight,
                        unit: loadType.loadUnit,
                        step: loadType.increment,
                        range: 0...300,
                        onChange: { set.weight = $0; set.updatedAt = Date() }
                    )
                }
            }

            if isTimed {
                BigStepper(
                    value: Double(set.durationSeconds ?? 30),
                    unit: "seconds",
                    step: 5,
                    range: 5...600,
                    onChange: { set.durationSeconds = Int($0); set.updatedAt = Date() }
                )
            } else {
                BigStepper(
                    value: Double(set.reps),
                    unit: "reps",
                    step: 1,
                    range: 0...100,
                    idPrefix: "setReps",
                    onChange: { set.reps = Int($0); set.updatedAt = Date() }
                )
            }
        }
    }
}

/// Easy / Moderate / Hard — with the reps-in-reserve anchor spelled out, so the rating means
/// something consistent session to session (PROJECT-PLAN §4).
struct DifficultyPicker: View {
    @Binding var difficulty: Difficulty
    /// Distinguishes the copy on the guided gap card from the one on the manual set row —
    /// both are on screen at once (the guided run covers the workout list).
    var idPrefix: String = "difficulty"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(Difficulty.allCases, id: \.self) { option in
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { difficulty = option }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: option.glyph)
                                .font(.system(size: 12, weight: .bold))
                            Text(option.label)
                                .font(Theme.rounded(13, weight: .bold))
                        }
                        .foregroundStyle(difficulty == option ? .white : option.tint)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            difficulty == option ? AnyShapeStyle(option.tint) : AnyShapeStyle(option.tint.opacity(0.12)),
                            in: .rect(cornerRadius: Theme.controlRadius - 2)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("\(idPrefix)-\(option.rawValue)")
                }
            }

            Text(difficulty.anchor)
                .font(Theme.rounded(11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .contentTransition(.opacity)
        }
    }
}

/// The clean-rep gate. Defaults to held; one tap says it broke — and a set that didn't hold
/// tempo never counts toward a weight increase.
struct TempoHeldToggle: View {
    @Binding var held: Bool

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { held.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: held ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 15, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(held ? "Tempo held" : "Tempo broke")
                        .font(Theme.rounded(13, weight: .bold))
                    Text(held ? "Cadence survived — these reps count" : "Form broke or you rushed — doesn't count")
                        .font(Theme.rounded(11, weight: .medium))
                        .opacity(0.8)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(held ? Color.green : Color.orange)
            .padding(.vertical, 9)
            .padding(.horizontal, 12)
            .background(
                (held ? Color.green : Color.orange).opacity(0.12),
                in: .rect(cornerRadius: Theme.controlRadius - 2)
            )
        }
        .buttonStyle(.plain)
    }
}
