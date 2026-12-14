import HealthKit
import SwiftData
import SwiftUI

/// Apple Health: connect, backfill what you've already done, and give the energy model a bodyweight.
///
/// The bodyweight ask is the honest part. Without it there is no calorie number at all — and that's
/// the correct behaviour, because a MET estimate against a made-up weight is a made-up number.
struct HealthCard: View {
    @Environment(\.modelContext) private var context

    @State private var isAuthorized = HealthKitService.shared.canWriteWorkouts
    @State private var unsyncedCount = 0
    @State private var healthBody: EnergyEstimator.Body?
    @State private var manualWeight: Double = BodyMetrics.manualWeightLb ?? 175
    @State private var isWorking = false
    @State private var message: String?

    private var resolvedBody: EnergyEstimator.Body? {
        BodyMetrics.resolve(healthKit: healthBody)
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Apple Health")

                if !HealthKitService.shared.isAvailable {
                    Text("Health isn't available on this device.")
                        .font(Theme.rounded(12, weight: .medium))
                        .foregroundStyle(.secondary)
                } else if !isAuthorized {
                    Text("Save your strength sessions to Health so they count toward your rings and sit alongside your cardio.")
                        .font(Theme.rounded(12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        Task { await connect() }
                    } label: {
                        Label("Connect to Health", systemImage: "heart.fill")
                    }
                    .buttonStyle(ProminentButtonStyle())
                    .accessibilityIdentifier("connect-health")
                } else {
                    connected
                }

                if let message {
                    Text(message)
                        .font(Theme.rounded(12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task { await refresh() }
    }

    @ViewBuilder
    private var connected: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text("Connected — new workouts are saved automatically.")
                .font(Theme.rounded(12, weight: .medium))
                .foregroundStyle(.secondary)
        }

        Divider().overlay(Theme.hairline)

        // Bodyweight. Health first; if it doesn't have one, this is the number the estimate uses.
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Bodyweight")
                    .font(Theme.rounded(13, weight: .bold))
                Spacer()
                if let health = healthBody {
                    Text("\((health.weightKg / 0.45359237).clean) lb · from Health")
                        .font(Theme.rounded(12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }

            if healthBody == nil {
                Text("Health has no weight for you, so calories can't be estimated without one. This stays on your phone.")
                    .font(Theme.rounded(11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                BigStepper(
                    value: manualWeight,
                    unit: "lb",
                    step: 1,
                    range: 60...500,
                    idPrefix: "bodyweight",
                    onChange: { manualWeight = $0; BodyMetrics.manualWeightLb = $0 }
                )
            }
        }

        Divider().overlay(Theme.hairline)

        // Backfill. Health accepts back-dated workouts, so everything you've already logged can go in.
        VStack(alignment: .leading, spacing: 8) {
            Text(unsyncedCount == 0
                 ? "Every workout is in Health."
                 : "\(unsyncedCount) past \(unsyncedCount == 1 ? "workout isn't" : "workouts aren't") in Health yet.")
                .font(Theme.rounded(12, weight: .medium))
                .foregroundStyle(.secondary)

            if unsyncedCount > 0 {
                Button {
                    Task { await backfill() }
                } label: {
                    Label(isWorking ? "Saving…" : "Add them to Health", systemImage: "arrow.up.heart")
                }
                .buttonStyle(ProminentButtonStyle())
                .disabled(isWorking)
                .accessibilityIdentifier("backfill-health")
            }
        }

        Divider().overlay(Theme.hairline)

        // The Watch's own workout beats our estimate: it has a heart rate, and ours is a model.
        VStack(alignment: .leading, spacing: 8) {
            Text("Wore your Apple Watch? Pull its heart rate and energy into these sessions — the estimate is replaced by what was actually measured.")
                .font(Theme.rounded(12, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                Task { await linkWatch() }
            } label: {
                Label(isWorking ? "Looking…" : "Link Apple Watch data", systemImage: "applewatch")
            }
            .buttonStyle(.plain)
            .font(Theme.rounded(14, weight: .bold))
            .foregroundStyle(Theme.accent)
            .disabled(isWorking)
            .accessibilityIdentifier("link-watch")
        }
    }

    private func connect() async {
        await HealthKitService.shared.requestAuthorization()
        await refresh()
        // Authorisation can be granted for writing and still refused for reading — HealthKit won't
        // tell us which. So say what we can see, not what we assume.
        if !HealthKitService.shared.canWriteWorkouts {
            message = "Health didn't grant permission to save workouts. You can turn it on in Settings › Health › Data Access › Steady Up."
        }
    }

    private func linkWatch() async {
        isWorking = true
        defer { isWorking = false }

        let result = await HealthKitService.shared.linkWatchWorkouts(context: context)
        message = result.linked == 0
            ? "No Apple Watch workouts matched your sessions. They keep their estimates."
            : "Linked \(result.linked) \(result.linked == 1 ? "session" : "sessions") to your Watch — real heart rate and energy, no longer an estimate."
        Haptics.success()
        await refresh()
    }

    private func refresh() async {
        isAuthorized = HealthKitService.shared.canWriteWorkouts
        unsyncedCount = HealthKitService.unsynced(context: context).count
        if isAuthorized {
            healthBody = await HealthKitService.shared.body()
        }
    }

    private func backfill() async {
        isWorking = true
        defer { isWorking = false }

        do {
            let result = try await HealthKitService.shared.backfill(context: context)
            message = result.written == 0
                ? "Nothing new to add."
                : "Added \(result.written) \(result.written == 1 ? "workout" : "workouts") to Health."
            if resolvedBody == nil {
                message = (message ?? "") + " Calories were left out — set a bodyweight and re-run to include them."
            }
            Haptics.success()
        } catch {
            message = error.localizedDescription
        }
        await refresh()
    }
}
