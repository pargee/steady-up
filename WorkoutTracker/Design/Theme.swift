import SwiftUI

/// Design tokens. Everything visual comes from here so screens stay consistent
/// and a restyle is a one-file change.
enum Theme {

    // MARK: Palette
    //
    // The accent deliberately avoids green/amber/red — those three are reserved for the
    // easy/moderate/hard difficulty semantics and must not be confusable with a button.

    static let accent = Color(red: 0.36, green: 0.35, blue: 0.97)      // electric indigo
    static let accentDeep = Color(red: 0.55, green: 0.36, blue: 0.96)  // violet

    static let accentGradient = LinearGradient(
        colors: [accent, accentDeep],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Screen background — near-black in dark mode, soft grey in light.
    static let background = Color(uiColor: .systemGroupedBackground)
    /// Card fill, one step up from the background.
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    /// Inset controls sitting *on* a card.
    static let well = Color(uiColor: .tertiarySystemGroupedBackground)

    static let hairline = Color.primary.opacity(0.08)

    /// A skipped training day. Deliberately rose, not the red used for a *hard* set — those reds
    /// would otherwise mean two unrelated things in one app.
    static let missed = Color(red: 0.85, green: 0.35, blue: 0.45)

    /// Superset identity — A, B, C, D.
    ///
    /// Painting every superset the same accent purple made the badge useless: its entire job is to
    /// tell you *which* pair you're on, and colour was saying "same thing" while the letter said
    /// otherwise. These are assigned by position and never cycled, so superset B is the same teal on
    /// Monday as on Thursday. They stay clear of the palettes that already mean something else:
    /// green/amber/red are set difficulty, rose is a missed day.
    private static let supersetTints: [Color] = [
        Color(red: 0.36, green: 0.35, blue: 0.97),   // A — indigo
        Color(red: 0.00, green: 0.63, blue: 0.61),   // B — teal
        Color(red: 0.85, green: 0.29, blue: 0.62),   // C — magenta
        Color(red: 0.24, green: 0.47, blue: 0.83)    // D — steel blue
    ]

    /// Falls back to the accent rather than inventing a hue for a fifth group — a generated colour
    /// would collide with something that already means something.
    static func supersetTint(_ label: String) -> Color {
        guard let letter = label.uppercased().unicodeScalars.first,
              case let index = Int(letter.value) - 65,
              supersetTints.indices.contains(index)
        else { return accent }
        return supersetTints[index]
    }

    // MARK: Metrics

    static let cardRadius: CGFloat = 22
    static let controlRadius: CGFloat = 14
    static let cardPadding: CGFloat = 16
    static let gutter: CGFloat = 16

    // MARK: Type
    //
    // Rounded + monospaced digits: numbers stay legible at a glance and don't
    // reflow while a timer or stepper is ticking.

    static func numeral(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }

    static func rounded(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

extension Difficulty {
    var tint: Color {
        switch self {
        case .easy: Color(red: 0.20, green: 0.78, blue: 0.53)   // mint
        case .moderate: Color(red: 0.98, green: 0.71, blue: 0.20) // amber
        case .hard: Color(red: 0.96, green: 0.34, blue: 0.35)   // coral red
        }
    }

    var glyph: String {
        switch self {
        case .easy: "arrow.down.circle.fill"
        case .moderate: "equal.circle.fill"
        case .hard: "flame.fill"
        }
    }
}
