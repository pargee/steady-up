import Foundation

#if canImport(ActivityKit)
import ActivityKit

/// The state the guided workout pushes to the Lock Screen and the Dynamic Island.
///
/// Compiled into BOTH the app and the widget extension — the app writes it, the widget renders it,
/// and they must agree byte for byte.
///
/// **The countdown is a `Date`, not a number of seconds, and that is the single most important
/// decision in this file.** Live Activity updates are budgeted, so an app that pushed a new value
/// every second would be throttled and the island would freeze. Instead we push a *deadline* and let
/// the widget render it with `Text(timerInterval:)`, which ticks locally at 60fps for free. The app
/// then only pushes on meaningful transitions — a new rep, a new phase, a rest starting.
struct WorkoutActivityAttributes: ActivityAttributes {

    struct ContentState: Codable, Hashable {
        /// "Flat DB Bench Press"
        var exercise: String
        /// "DOWN", "REST", "SWITCH" — what you're doing right now.
        var phase: String
        /// "Rep 3/8", "Superset swap", "Next: One-Arm DB Row" — the line under the phase.
        var detail: String
        /// Tiny — for the collapsed Dynamic Island, which has room for about six characters:
        /// "SET 2", "REST", "SWAP", "NEXT", "SWITCH".
        var compactLabel: String

        /// When the current phase ends. The widget renders the countdown from this locally, so the
        /// app doesn't have to push once a second.
        var phaseEndsAt: Date?
        /// Frozen: show the time left, but stopped.
        var isPaused: Bool
        /// Seconds left in the phase when paused (a running countdown makes no sense frozen).
        var pausedSecondsRemaining: Int

        var completedSets: Int
        var totalSets: Int
        /// Work left in the whole session, so the island can say "18 min left".
        var sessionSecondsRemaining: Int

        var isFinished: Bool

        var progress: Double {
            totalSets == 0 ? 0 : Double(completedSets) / Double(totalSets)
        }
    }

    /// Doesn't change for the life of the activity.
    var focusLabel: String
}
#endif
