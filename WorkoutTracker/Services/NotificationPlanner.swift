import Foundation

/// What to notify, and — more importantly — what *not* to.
///
/// A training app that pings you on rest days, or nags you about a workout you already did, teaches
/// you to swipe it away without reading. Every rule here exists to make the notification worth the
/// interruption: it fires only on days you're actually meant to train, never on a bonus day you've
/// been given permission to skip, and never once the day's work is already logged.
///
/// Pure by design — no UNUserNotificationCenter, no SwiftData — so the rules can be tested rather
/// than trusted.
enum NotificationPlanner {

    struct Reminder: Equatable {
        /// Stable, so rescheduling replaces rather than duplicates.
        var id: String
        var weekday: Weekday
        var hour: Int
        var minute: Int
        var title: String
        var body: String
    }

    struct Plan: Equatable {
        var weekday: Weekday
        var focusLabel: String
        var isBonus: Bool
    }

    static func reminders(
        for days: [Plan],
        hour: Int,
        minute: Int,
        includeBonusDays: Bool
    ) -> [Reminder] {
        days
            .filter { includeBonusDays || !$0.isBonus }
            .map { day in
                Reminder(
                    id: "training-\(day.weekday.rawValue)",
                    weekday: day.weekday,
                    hour: hour,
                    minute: minute,
                    // The focus, not "time to work out" — you decide whether to go based on what it is.
                    title: day.isBonus ? "Bonus: \(day.focusLabel.sentenceCasedFocus)" : day.focusLabel.sentenceCasedFocus,
                    body: day.isBonus
                        ? "Optional today. Take it if you've got the time."
                        : "Today's session is ready when you are."
                )
            }
    }

    /// The celebration. Fired only when the engine says you've *earned* something — never for
    /// merely showing up, which would make it noise.
    static func levelUpBody(_ headlines: [String]) -> String? {
        guard !headlines.isEmpty else { return nil }
        switch headlines.count {
        case 1:
            return "\(headlines[0]) — you earned it."
        case 2:
            return "\(headlines[0]) and \(headlines[1]) — you earned them."
        default:
            return "\(headlines[0]), \(headlines[1]) and \(headlines.count - 2) more went up. You earned them."
        }
    }
}
