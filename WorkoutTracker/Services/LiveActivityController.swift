import Foundation

#if canImport(ActivityKit)
import ActivityKit

/// Drives the Lock Screen / Dynamic Island activity for a guided workout.
///
/// **Update policy is the whole game here.** ActivityKit budgets updates, so pushing once a second
/// would get throttled and the island would go stale mid-set — worse than not having it. So:
///
/// - The countdown is pushed as a **deadline** (`phaseEndsAt`), and the widget renders it with
///   `Text(timerInterval:)`, which ticks locally for free.
/// - The app only pushes when something *meaningful* changes: a new rep, a new phase, a rest
///   starting, pause, finish. That's roughly one push every few seconds, not sixty a minute.
@MainActor
final class LiveActivityController {
    static let shared = LiveActivityController()

    private var activity: Activity<WorkoutActivityAttributes>?

    private var isEnabled: Bool {
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    func start(focusLabel: String, state: WorkoutActivityAttributes.ContentState) {
        guard isEnabled, activity == nil else { return }
        do {
            activity = try Activity.request(
                attributes: WorkoutActivityAttributes(focusLabel: focusLabel),
                content: .init(state: state, staleDate: nil)
            )
        } catch {
            // A Live Activity is a nicety — never let it take the workout down with it.
            print("[LiveActivity] Could not start: \(error.localizedDescription)")
        }
    }

    func update(_ state: WorkoutActivityAttributes.ContentState) {
        guard let activity else { return }
        Task {
            await activity.update(.init(state: state, staleDate: nil))
        }
    }

    func end(_ state: WorkoutActivityAttributes.ContentState?) {
        guard let activity else { return }
        let final = state
        self.activity = nil
        Task {
            if let final {
                await activity.end(.init(state: final, staleDate: nil), dismissalPolicy: .after(.now + 5))
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
#endif
