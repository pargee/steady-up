import SwiftUI

/// Chart tokens, kept apart from `Theme` because charts have their own constraints: the mark colour
/// has to clear 3:1 against the surface it sits on, in *both* modes, and dark is a deliberately
/// chosen step rather than an automatic flip of the light one.
///
/// Both steps were run through the palette validator (lightness band, chroma floor, contrast):
///   light #5C59F7 on #FCFCFB — PASS
///   dark  #7B78FF on #1A1A19 — PASS   (the app's indigo #8B87FF FAILED the dark lightness band)
enum ChartStyle {

    /// Every chart here plots a single measure, so there's one series colour and no legend —
    /// the title names it. Categorical hues would imply an identity that isn't there.
    static let series = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.482, green: 0.471, blue: 1.0, alpha: 1)     // #7B78FF
            : UIColor(red: 0.361, green: 0.349, blue: 0.969, alpha: 1)   // #5C59F7
    })

    /// Fill under a line — the same hue, dropped back so the line stays the figure.
    static let seriesFill = LinearGradient(
        colors: [series.opacity(0.22), series.opacity(0.02)],
        startPoint: .top,
        endPoint: .bottom
    )

    /// Grid and axes are recessive: they orient, they don't compete with the data.
    static let grid = Color.primary.opacity(0.06)
    static let axisLabel = Color.secondary

    static let markCornerRadius: CGFloat = 4
    static let lineWidth: CGFloat = 2
    static let pointSize: CGFloat = 34   // ≥ 8pt across
    static let plotHeight: CGFloat = 180
}
