import UIKit

/// Thin wrapper so views don't each spin up their own generators.
/// Logging a set mid-workout is a glance-free interaction — the feedback carries real weight.
@MainActor
enum Haptics {
    private static let selection = UISelectionFeedbackGenerator()
    private static let impact = UIImpactFeedbackGenerator(style: .medium)
    private static let notice = UINotificationFeedbackGenerator()

    /// Stepper increments.
    static func tick() {
        selection.selectionChanged()
    }

    /// A set is logged.
    static func logged() {
        impact.impactOccurred()
    }

    /// Session finished.
    static func success() {
        notice.notificationOccurred(.success)
    }
}
