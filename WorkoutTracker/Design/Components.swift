import SwiftUI

/// Rounded card surface used for every content block in the app.
struct Card<Content: View>: View {
    var padding: CGFloat = Theme.cardPadding
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: Theme.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            )
    }
}

/// Small capsule label — tempo, superset group, muscle, "Bonus", etc.
struct Pill: View {
    let text: String
    var systemImage: String?
    var tint: Color = .secondary
    var filled: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).font(.system(size: 10, weight: .bold))
            }
            Text(text)
                .font(Theme.rounded(12, weight: .semibold))
        }
        .foregroundStyle(filled ? .white : tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(filled ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.12)), in: .capsule)
    }
}

/// The one big call-to-action style — gradient fill, full width.
struct ProminentButtonStyle: ButtonStyle {
    var tint: LinearGradient = Theme.accentGradient

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.rounded(17, weight: .bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(tint, in: .rect(cornerRadius: Theme.controlRadius + 2))
            .shadow(color: Theme.accent.opacity(0.28), radius: 14, y: 6)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// Quiet secondary action — used for Skip / Override / Add set.
struct SoftButtonStyle: ButtonStyle {
    var tint: Color = Theme.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.rounded(15, weight: .semibold))
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(tint.opacity(0.12), in: .rect(cornerRadius: Theme.controlRadius))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

/// Section heading with optional trailing accessory.
struct SectionHeader<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(Theme.rounded(12, weight: .bold))
                .kerning(0.8)
                .foregroundStyle(.secondary)
            Spacer()
            accessory
        }
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(_ title: String) {
        self.init(title: title) { EmptyView() }
    }
}

/// A −/+ stepper wrapped around a big numeral. Used for weight, reps and duration.
/// Holding a button repeats, so dialling 30 → 60 lb doesn't take six taps.
struct BigStepper: View {
    let value: Double
    let unit: String
    var step: Double = 1
    var range: ClosedRange<Double> = 0...999
    var format: (Double) -> String = { $0.clean }
    /// Gives the −/+ buttons stable identifiers for UI tests.
    var idPrefix: String?
    let onChange: (Double) -> Void

    var body: some View {
        HStack(spacing: 6) {
            stepButton(systemName: "minus", delta: -step)

            VStack(spacing: 0) {
                Text(format(value))
                    .font(Theme.numeral(24))
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.18), value: value)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if !unit.isEmpty {
                    Text(unit)
                        .font(Theme.rounded(10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            // Flexible, not fixed: two of these sit side by side, and a rigid width here
            // overflows the scroll viewport and drags the whole card off-screen.
            .frame(maxWidth: .infinity)

            stepButton(systemName: "plus", delta: step)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .background(Theme.well, in: .rect(cornerRadius: Theme.controlRadius))
    }

    private func stepButton(systemName: String, delta: Double) -> some View {
        Button {
            commit(delta)
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .bold))
                .frame(width: 32, height: 32)
                .background(Theme.card, in: .circle)
                .foregroundStyle(Theme.accent)
        }
        .buttonStyle(.plain)
        .contentShape(.circle)
        .accessibilityIdentifier(idPrefix.map { "\($0)-\(systemName)" } ?? "")
        // Repeat-on-hold for fast dialling. The Button already handles the single tap, so the
        // repeat must not begin until well past a normal tap — otherwise a slightly slow press
        // commits twice.
        .onLongPressGesture(minimumDuration: 0.4, perform: {}, onPressingChanged: { pressing in
            if pressing {
                RepeatTimer.shared.startAfterHold { commit(delta) }
            } else {
                RepeatTimer.shared.stop()
            }
        })
    }

    private func commit(_ delta: Double) {
        let next = (value + delta).clamped(to: range)
        guard next != value else { return }
        onChange(next)
        Haptics.tick()
    }
}

/// Drives press-and-hold repeat for `BigStepper`.
@MainActor
final class RepeatTimer {
    static let shared = RepeatTimer()
    private var holdTimer: Timer?
    private var repeatTimer: Timer?

    /// Waits out a normal tap, then repeats until the finger lifts.
    func startAfterHold(_ action: @escaping () -> Void) {
        stop()
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { _ in
                    Task { @MainActor in action() }
                }
            }
        }
    }

    func stop() {
        holdTimer?.invalidate()
        holdTimer = nil
        repeatTimer?.invalidate()
        repeatTimer = nil
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
