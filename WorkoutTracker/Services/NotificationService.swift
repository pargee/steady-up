import Foundation
import SwiftData
import UserNotifications

/// Local notifications: a nudge on training days, and a celebration when you've earned a weight.
///
/// The whole risk with a fitness reminder is that it becomes wallpaper. So there are only two, both
/// rationed: the training-day nudge (never on a rest day, never on a bonus day unless you ask, and
/// cancelled the moment you log the session) and a level-up, which fires only when the progression
/// engine says the load actually goes up.
@MainActor
enum NotificationService {

    private static let center = UNUserNotificationCenter.current()

    private static let enabledKey = "notify.enabled"
    private static let hourKey = "notify.hour"
    private static let minuteKey = "notify.minute"
    private static let bonusKey = "notify.includeBonus"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var hour: Int {
        get { UserDefaults.standard.object(forKey: hourKey) as? Int ?? 17 }
        set { UserDefaults.standard.set(newValue, forKey: hourKey) }
    }

    static var minute: Int {
        get { UserDefaults.standard.object(forKey: minuteKey) as? Int ?? 30 }
        set { UserDefaults.standard.set(newValue, forKey: minuteKey) }
    }

    static var includeBonusDays: Bool {
        get { UserDefaults.standard.bool(forKey: bonusKey) }
        set { UserDefaults.standard.set(newValue, forKey: bonusKey) }
    }

    @discardableResult
    static func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    // MARK: Training-day nudges

    /// Rebuilds every training-day reminder from the current schedule. Call whenever the schedule or
    /// the settings change — the reminders carry stable ids, so this replaces rather than stacks.
    static func rescheduleTrainingDays(context: ModelContext) async {
        center.removePendingNotificationRequests(
            withIdentifiers: Weekday.allCases.map { "training-\($0.rawValue)" }
        )

        guard isEnabled, await authorizationStatus() == .authorized else { return }

        let schedule = (try? context.fetch(FetchDescriptor<WeeklySchedule>()))?.first
        let plans = (schedule?.orderedDays ?? [])
            .filter { $0.dayType != .rest }
            .map {
                NotificationPlanner.Plan(
                    weekday: $0.weekday,
                    focusLabel: $0.focusLabel,
                    isBonus: $0.dayType == .bonus
                )
            }

        let reminders = NotificationPlanner.reminders(
            for: plans,
            hour: hour,
            minute: minute,
            includeBonusDays: includeBonusDays
        )

        for reminder in reminders {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default

            var components = DateComponents()
            components.weekday = reminder.weekday.rawValue
            components.hour = reminder.hour
            components.minute = reminder.minute

            let request = UNNotificationRequest(
                identifier: reminder.id,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            )
            try? await center.add(request)
        }
    }

    /// You've trained. Don't nag about today.
    ///
    /// The weekly trigger repeats, so it can't simply be removed — removing it would kill next week's
    /// too. Instead the *delivered* and pending ones for today are cleared; the repeating trigger
    /// fires again next week untouched.
    static func cancelToday() {
        let id = "training-\(Weekday.today.rawValue)"
        center.removeDeliveredNotifications(withIdentifiers: [id])
    }

    // MARK: Level-up

    /// Fires the morning of your next session, not the instant you finish — you're standing in the
    /// gym holding a phone that already told you. It's worth something when you're deciding whether
    /// to go.
    static func scheduleLevelUp(headlines: [String], on nextTrainingDay: Date?) async {
        center.removePendingNotificationRequests(withIdentifiers: ["level-up"])

        guard isEnabled,
              await authorizationStatus() == .authorized,
              let body = NotificationPlanner.levelUpBody(headlines),
              let day = nextTrainingDay
        else { return }

        let content = UNMutableNotificationContent()
        content.title = "You went up"
        content.body = body
        content.sound = .default

        var components = Calendar.current.dateComponents([.year, .month, .day], from: day)
        components.hour = hour
        components.minute = minute

        let request = UNNotificationRequest(
            identifier: "level-up",
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
        try? await center.add(request)
    }

    /// The next day the schedule says you train — where a level-up notice is actually useful.
    static func nextTrainingDay(after date: Date, context: ModelContext) -> Date? {
        guard let schedule = (try? context.fetch(FetchDescriptor<WeeklySchedule>()))?.first else { return nil }
        let training = Swift.Set(
            schedule.orderedDays
                .filter { $0.dayType == .workout || (includeBonusDays && $0.dayType == .bonus) }
                .map(\.weekday.rawValue)
        )
        guard !training.isEmpty else { return nil }

        let calendar = Calendar.current
        for offset in 1...7 {
            guard let candidate = calendar.date(byAdding: .day, value: offset, to: date) else { continue }
            if training.contains(calendar.component(.weekday, from: candidate)) {
                return calendar.startOfDay(for: candidate)
            }
        }
        return nil
    }

    static func cancelAll() {
        center.removeAllPendingNotificationRequests()
    }
}
