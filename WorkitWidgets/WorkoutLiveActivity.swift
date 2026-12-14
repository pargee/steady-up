import ActivityKit
import SwiftUI
import WidgetKit

/// The guided workout on the Lock Screen and in the Dynamic Island.
///
/// Everything time-based is rendered with `Text(timerInterval:)` so it ticks locally — the app
/// pushes a deadline, not a number, and therefore doesn't need an update per second.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            LockScreenView(state: context.state, focus: context.attributes.focusLabel)
                .activityBackgroundTint(Color.black.opacity(0.35))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.phase)
                            .font(.system(size: 22, weight: .heavy, design: .rounded))
                            .foregroundStyle(phaseTint(context.state))
                        Text(context.state.detail)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        countdown(context.state)
                            .font(.system(size: 22, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(phaseTint(context.state))
                        Text("\(context.state.completedSets)/\(context.state.totalSets) sets")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressView(value: context.state.progress)
                            .tint(.indigo)
                        Text(context.state.exercise)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                // Say WHAT the timer is counting. A bare clock in the island is ambiguous — you
                // can't tell a working set from a rest without unlocking the phone.
                HStack(spacing: 3) {
                    Image(systemName: context.state.isPaused ? "pause.fill" : "figure.strengthtraining.traditional")
                        .font(.system(size: 12, weight: .bold))
                    Text(context.state.compactLabel)
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(phaseTint(context.state))
            } compactTrailing: {
                countdown(context.state)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(phaseTint(context.state))
                    // A running MM:SS is wider than the compact slot allows, so reserve for it.
                    .frame(width: 44)
            } minimal: {
                Image(systemName: context.state.isPaused ? "pause.fill" : "figure.strengthtraining.traditional")
                    .foregroundStyle(phaseTint(context.state))
            }
            .keylineTint(.indigo)
        }
    }

    /// Paused shows a frozen number; running shows a locally-ticking countdown.
    @ViewBuilder
    private func countdown(_ state: WorkoutActivityAttributes.ContentState) -> some View {
        if state.isFinished {
            Text("Done")
        } else if state.isPaused || state.phaseEndsAt == nil {
            Text(clock(state.pausedSecondsRemaining))
        } else if let end = state.phaseEndsAt {
            Text(timerInterval: Date.now...end, countsDown: true)
                .multilineTextAlignment(.trailing)
        }
    }

    private func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", max(seconds, 0) / 60, max(seconds, 0) % 60)
    }

    private func phaseTint(_ state: WorkoutActivityAttributes.ContentState) -> Color {
        if state.isFinished { return .green }
        if state.isPaused { return .orange }
        switch state.phase {
        case "REST", "SWAP", "NEXT": return .green   // the cooldown
        case "SWITCH": return .mint
        default: return .indigo                       // working
        }
    }
}

/// The Lock Screen / banner presentation. Bigger, so it can afford the exercise name.
private struct LockScreenView: View {
    let state: WorkoutActivityAttributes.ContentState
    let focus: String

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(state.exercise.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .kerning(0.8)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(state.isFinished ? "Workout complete" : state.phase)
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)

                Text(state.detail)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 3) {
                if state.isFinished {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.green)
                } else if state.isPaused, let _ = state.phaseEndsAt {
                    Text(clock(state.pausedSecondsRemaining))
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                } else if let end = state.phaseEndsAt {
                    Text(timerInterval: Date.now...end, countsDown: true)
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(width: 96, alignment: .trailing)
                }

                Text("\(state.completedSets)/\(state.totalSets) sets · \(state.sessionSecondsRemaining / 60) min left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(16)
    }

    private func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", max(seconds, 0) / 60, max(seconds, 0) % 60)
    }
}
