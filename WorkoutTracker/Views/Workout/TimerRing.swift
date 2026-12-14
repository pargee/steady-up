import SwiftUI

/// A draining countdown ring. Replaces the big flashing numeral — a digit re-rendering every second
/// is hard to track mid-rep, whereas a ring you read peripherally without parsing anything.
///
/// Two behaviours that matter, both learned the hard way:
/// - It **snaps** back to full at the start of a phase and drains *down* to empty. It never
///   animates back up: a ring lerping toward full reads as "filling", which is the opposite of
///   what's happening.
/// - The consumed edge sweeps **clockwise** from 12 o'clock, like an analog clock timer.
struct TimerRing: View {
    /// Seconds left in the phase.
    let remaining: Int
    /// What the phase started as — the ring drains against this.
    let total: Int
    /// The word in the middle: DOWN, UP, REST…
    let caption: String
    var subtitle: String?
    var isPaused: Bool = false
    /// A hold is the ring sitting at empty with the word HOLD — no second countdown competing for
    /// your attention at the bottom of a rep. You're squeezing, not reading. Ditto the rep reset:
    /// a 1–3s beat doesn't need a bar.
    var drained: Bool = false
    /// Colour for the drained state. Red for a hold (you're under load); muted for a reset (you're
    /// not doing anything).
    var drainedTint: Color?
    /// Identity of the phase. When it changes the ring snaps back to full *in place* — replacing
    /// the view with `.id()` instead would leave two rings on screen during the swap.
    let phaseKey: String
    var diameter: CGFloat = 260

    /// Where the arc actually is. Owned by the view so it can be snapped without animating.
    @State private var displayed: Double = 1

    /// The value to coast to over the next second — i.e. where the ring will be when this second
    /// has elapsed. Animating toward *this* is what makes the drain continuous instead of stepped,
    /// and what lets it reach a true zero at the end of the phase.
    private var target: Double {
        guard total > 0 else { return 0 }
        return max(0, min(1, Double(remaining - 1) / Double(total)))
    }

    /// Green while there's time, red as it runs out. Hue 0.33 (green) → 0.0 (red).
    private var tint: Color {
        if isPaused { return .orange }
        if drained { return drainedTint ?? Color(hue: 0, saturation: 0.85, brightness: 0.82) }
        return Color(hue: 0.33 * displayed, saturation: 0.85, brightness: 0.82)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.well, lineWidth: 20)

            if !drained {
                Circle()
                    // Trim the *start*: the consumed edge sweeps clockwise from 12 o'clock.
                    .trim(from: 1 - displayed, to: 1)
                    .stroke(tint, style: StrokeStyle(lineWidth: 20, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }

            VStack(spacing: 4) {
                Text(caption.uppercased())
                    .font(Theme.rounded(34, weight: .heavy))
                    .kerning(1.5)
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .accessibilityIdentifier("guidedCaption")

                // No number on a hold or a reset — that's what was competing with the rep. But the
                // space is still reserved: dropping the text outright re-centres the caption and
                // the whole ring visibly jumps.
                ZStack {
                    if drained {
                        Text("0")
                            .font(Theme.numeral(22, weight: .semibold))
                            .opacity(0)
                            .accessibilityHidden(true)
                    } else {
                        Text("\(remaining)")
                            .font(Theme.numeral(22, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("guidedCount")
                    }
                }

                if let subtitle {
                    Text(subtitle)
                        .font(Theme.rounded(12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                }
            }
            .padding(.horizontal, 30)
        }
        .frame(width: diameter, height: diameter)
        .onAppear { snapFull() }
        .onChange(of: phaseKey) { _, _ in snapFull() }
        .onChange(of: remaining) { _, _ in coast() }
    }

    /// A new phase: instantly whole again, then start draining. Never animate *up* — a ring
    /// filling toward full reads as the opposite of what's happening.
    private func snapFull() {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { displayed = 1 }
        coast()
    }

    private func coast() {
        guard !drained else { return }
        withAnimation(isPaused ? nil : .linear(duration: 1)) {
            displayed = target
        }
    }
}

/// The same ring for rest gaps, where a clock (1:15) reads better than a bare second count.
struct GapRing: View {
    let remaining: Int
    let total: Int
    let caption: String
    var isPaused: Bool = false
    let phaseKey: String

    @State private var displayed: Double = 1

    private var target: Double {
        guard total > 0 else { return 0 }
        return max(0, min(1, Double(remaining - 1) / Double(total)))
    }

    private var tint: Color {
        isPaused ? .orange : Color(hue: 0.33 * displayed, saturation: 0.85, brightness: 0.82)
    }

    private var clock: String {
        String(format: "%d:%02d", remaining / 60, remaining % 60)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.well, lineWidth: 14)

            Circle()
                .trim(from: 1 - displayed, to: 1)
                .stroke(tint, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))

            VStack(spacing: 1) {
                Text(caption.uppercased())
                    .font(Theme.rounded(11, weight: .bold))
                    .kerning(1.2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityIdentifier("guidedGapTitle")
                Text(clock)
                    .font(Theme.numeral(38))
                    .foregroundStyle(tint)
                    .accessibilityIdentifier("guidedCount")
            }
        }
        .frame(width: 150, height: 150)
        .onAppear { snapFull() }
        .onChange(of: phaseKey) { _, _ in snapFull() }
        .onChange(of: remaining) { _, _ in coast() }
    }

    private func snapFull() {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { displayed = 1 }
        coast()
    }

    private func coast() {
        withAnimation(isPaused ? nil : .linear(duration: 1)) {
            displayed = target
        }
    }
}
