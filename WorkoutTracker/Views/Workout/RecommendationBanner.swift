import SwiftUI

/// The coaching line: what to aim for, and why. This is the difference between a logbook and a
/// program — without it you'd be doing the double-progression bookkeeping in your head.
struct RecommendationBanner: View {
    let recommendation: ProgressionEngine.Recommendation
    /// What you did last time, if anything.
    var lastSummary: String?
    var lastTempoBroke: Bool = false

    private var tint: Color {
        switch recommendation.action {
        case .addLoad, .addTime: .green      // earned it
        case .consolidate: Theme.accent      // one more clean session
        case .holdReps: .orange              // something said back off
        case .reduceLoad: .red               // the weight is too heavy — this is not a nudge
        case .calibrate: .secondary
        case .addReps, .maintain: Theme.accent
        }
    }

    private var glyph: String {
        switch recommendation.action {
        case .addLoad: "arrow.up.circle.fill"
        case .reduceLoad: "arrow.down.circle.fill"
        case .addTime: "timer"
        case .consolidate: "target"
        case .holdReps: "hand.raised.fill"
        case .calibrate: "sparkles"
        case .addReps: "plus.circle.fill"
        case .maintain: "repeat"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let lastSummary {
                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Last: \(lastSummary)")
                        .font(Theme.rounded(12, weight: .semibold))
                    if lastTempoBroke {
                        Text("· tempo broke")
                            .font(Theme.rounded(12, weight: .medium))
                            .foregroundStyle(.orange)
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 9) {
                Image(systemName: glyph)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)

                VStack(alignment: .leading, spacing: 2) {
                    Text(recommendation.headline)
                        .font(Theme.rounded(14, weight: .bold))
                        .foregroundStyle(tint)
                        .accessibilityIdentifier("recommendationHeadline")
                    Text(recommendation.note)
                        .font(Theme.rounded(12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("recommendationNote")
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(tint.opacity(0.10), in: .rect(cornerRadius: Theme.controlRadius - 2))
        }
    }
}
