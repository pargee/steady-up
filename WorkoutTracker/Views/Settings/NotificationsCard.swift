import SwiftData
import SwiftUI
import UserNotifications

/// Two notifications, both rationed.
///
/// The nudge fires only on days the schedule actually says you train — never a rest day, never a
/// bonus day unless you opt in, and it's cleared the moment you log the session. The other fires
/// only when the engine says you *earned* a heavier load, and it lands the morning of your next
/// session, when it can still change what you do. Anything more and you'd learn to swipe them away.
struct NotificationsCard: View {
    @Environment(\.modelContext) private var context

    @State private var isEnabled = NotificationService.isEnabled
    @State private var includeBonus = NotificationService.includeBonusDays
    @State private var time = Date()
    @State private var isDenied = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Reminders")

                Toggle(isOn: $isEnabled) {
                    Text("Nudge me on training days")
                        .font(Theme.rounded(14, weight: .semibold))
                }
                .tint(Theme.accent)
                .accessibilityIdentifier("notifications-toggle")
                .onChange(of: isEnabled) { _, newValue in
                    Task { await toggle(newValue) }
                }

                if isDenied {
                    Text("Notifications are turned off for Steady Up in iOS Settings › Notifications.")
                        .font(Theme.rounded(12, weight: .medium))
                        .foregroundStyle(Theme.missed)
                        .fixedSize(horizontal: false, vertical: true)
                } else if isEnabled {
                    Divider().overlay(Theme.hairline)

                    DatePicker(
                        "Time",
                        selection: $time,
                        displayedComponents: .hourAndMinute
                    )
                    .font(Theme.rounded(14, weight: .semibold))
                    .onChange(of: time) { _, newValue in
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                        NotificationService.hour = parts.hour ?? 17
                        NotificationService.minute = parts.minute ?? 30
                        Task { await NotificationService.rescheduleTrainingDays(context: context) }
                    }

                    Toggle(isOn: $includeBonus) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Include bonus days")
                                .font(Theme.rounded(14, weight: .semibold))
                            Text("Wednesday and Saturday are optional by design.")
                                .font(Theme.rounded(11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(Theme.accent)
                    .onChange(of: includeBonus) { _, newValue in
                        NotificationService.includeBonusDays = newValue
                        Task { await NotificationService.rescheduleTrainingDays(context: context) }
                    }

                    Text("Nothing on rest days, and nothing once the day's session is logged.")
                        .font(Theme.rounded(11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        var parts = DateComponents()
        parts.hour = NotificationService.hour
        parts.minute = NotificationService.minute
        time = Calendar.current.date(from: parts) ?? Date()

        let status = await NotificationService.authorizationStatus()
        isDenied = status == .denied && NotificationService.isEnabled
    }

    private func toggle(_ on: Bool) async {
        NotificationService.isEnabled = on

        guard on else {
            NotificationService.cancelAll()
            isDenied = false
            return
        }

        let status = await NotificationService.authorizationStatus()
        if status == .notDetermined {
            _ = await NotificationService.requestAuthorization()
        }

        let settled = await NotificationService.authorizationStatus()
        isDenied = settled == .denied
        if isDenied {
            // Don't leave a toggle claiming something the system won't do.
            isEnabled = false
            NotificationService.isEnabled = false
            return
        }

        await NotificationService.rescheduleTrainingDays(context: context)
        Haptics.tick()
    }
}
