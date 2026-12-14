import SwiftData
import SwiftUI

/// Edit the four tempo phases for a set. Inherits from the plan; overriding is one tap.
struct TempoEditorSheet: View {
    @Bindable var setLog: SetLog
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    private var tempo: Tempo { setLog.tempoActual ?? .standard }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text(tempo.display)
                    .font(Theme.numeral(48))
                    .padding(.top, 8)

                Text("eccentric · bottom hold · concentric · top hold")
                    .font(Theme.rounded(11, weight: .medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    phase("Down", value: tempo.eccentric) { update(\.eccentric, $0) }
                    phase("Hold", value: tempo.bottomPause) { update(\.bottomPause, $0) }
                    phase("Up", value: tempo.concentric) { update(\.concentric, $0) }
                    phase("Top", value: tempo.topPause) { update(\.topPause, $0) }
                }

                VStack(spacing: 8) {
                    SectionHeader("Presets")
                    HStack(spacing: 8) {
                        preset("4/0/2/0", tempo: .standard, accessory: false)
                        // The 20/20 finisher is logged but excluded from progression, so the
                        // preset flags it as an accessory set — matching PROGRAM.md.
                        preset("20/20 Finisher", tempo: Tempo(eccentric: 20, bottomPause: 0, concentric: 20, topPause: 0), accessory: true)
                    }
                }

                Spacer()
            }
            .padding(Theme.gutter)
            .background(Theme.background)
            .navigationTitle("Tempo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.font(.body.weight(.semibold))
                }
            }
        }
    }

    private func phase(_ label: String, value: Int, onChange: @escaping (Int) -> Void) -> some View {
        VStack(spacing: 6) {
            Text(label)
                .font(Theme.rounded(11, weight: .bold))
                .foregroundStyle(.secondary)
            BigStepper(
                value: Double(value),
                unit: "sec",
                step: 1,
                range: 0...30,
                onChange: { onChange(Int($0)) }
            )
        }
    }

    private func preset(_ label: String, tempo newTempo: Tempo, accessory: Bool) -> some View {
        Button {
            setLog.tempoActual = newTempo
            setLog.isAccessory = accessory
            setLog.updatedAt = Date()
            try? context.save()
            Haptics.tick()
        } label: {
            Text(label)
        }
        .buttonStyle(SoftButtonStyle())
    }

    /// Tempo is a value type, so mutate a copy and write it back.
    private func update(_ keyPath: WritableKeyPath<Tempo, Int>, _ value: Int) {
        var next = tempo
        next[keyPath: keyPath] = value
        setLog.tempoActual = next
        setLog.updatedAt = Date()
    }
}
