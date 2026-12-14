import Charts
import SwiftUI

/// Volume per week. Bars, because the job is magnitude-over-time and each week is a discrete bucket.
/// Empty weeks are drawn as empty, not dropped — a lay-off is information.
struct WeeklyVolumeChart: View {
    let weeks: [ProgressStats.WeekVolume]
    @State private var selected: Date?

    private var selectedWeek: ProgressStats.WeekVolume? {
        guard let selected else { return nil }
        return weeks.min {
            abs($0.weekStart.timeIntervalSince(selected)) < abs($1.weekStart.timeIntervalSince(selected))
        }
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Weekly volume") {
                    // The selection annotation doubles as the direct label — no number on every bar.
                    if let week = selectedWeek {
                        Text("\(week.volume.compactVolume) lb · \(week.sets) sets")
                            .font(Theme.rounded(12, weight: .bold))
                            .foregroundStyle(.secondary)
                    } else if let last = weeks.last(where: { $0.volume > 0 }) {
                        Text("\(last.volume.compactVolume) lb this week")
                            .font(Theme.rounded(12, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                }

                Chart(weeks) { week in
                    BarMark(
                        x: .value("Week", week.weekStart, unit: .weekOfYear),
                        y: .value("Volume", week.volume)
                    )
                    .foregroundStyle(ChartStyle.series)
                    .opacity(selectedWeek == nil || selectedWeek == week ? 1 : 0.35)
                    .cornerRadius(ChartStyle.markCornerRadius)
                }
                .chartXSelection(value: $selected)
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine().foregroundStyle(ChartStyle.grid)
                        AxisValueLabel {
                            if let volume = value.as(Double.self) {
                                Text(volume.compactVolume)
                                    .font(Theme.rounded(10, weight: .medium))
                                    .foregroundStyle(ChartStyle.axisLabel)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { value in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .font(Theme.rounded(10, weight: .medium))
                            .foregroundStyle(ChartStyle.axisLabel)
                    }
                }
                .frame(height: ChartStyle.plotHeight)
            }
        }
    }
}

/// Where the work went. Horizontal bars sorted by magnitude — the ranking *is* the answer to
/// "am I neglecting something?". Deliberately not a pie: you can't compare wedges.
struct MuscleVolumeChart: View {
    let muscles: [ProgressStats.MuscleVolume]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Sets by muscle") {
                    Text("last 4 weeks")
                        .font(Theme.rounded(12, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Chart(muscles) { muscle in
                    BarMark(
                        x: .value("Sets", muscle.sets),
                        y: .value("Muscle", muscle.muscle)
                    )
                    .foregroundStyle(ChartStyle.series)
                    .cornerRadius(ChartStyle.markCornerRadius)
                    // Direct label on every bar is fine here: one row each, no crowding.
                    .annotation(position: .trailing, alignment: .leading) {
                        Text("\(muscle.sets)")
                            .font(Theme.rounded(10, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(preset: .aligned, position: .leading) { _ in
                        // Explicitly Color.primary: inside a Chart, a bare `.primary` resolves to
                        // the *plot's* style, which painted every muscle name indigo. Text wears
                        // text tokens; the bar carries the colour.
                        AxisValueLabel()
                            .font(Theme.rounded(11, weight: .semibold))
                            .foregroundStyle(Color.primary)
                    }
                }
                // Room for the label *and* the bar on each row, or the last muscle clips.
                .frame(height: CGFloat(muscles.count) * 34 + 16)
            }
        }
    }
}

/// Top-set weight over time. A line, because the job is change-over-time on a continuous measure —
/// and the whole point of double progression is watching this staircase climb.
struct ExerciseWeightChart: View {
    let points: [ProgressStats.ExercisePoint]
    let unit: String
    @State private var selected: Date?

    private var selectedPoint: ProgressStats.ExercisePoint? {
        guard let selected else { return nil }
        return points.min {
            abs($0.date.timeIntervalSince(selected)) < abs($1.date.timeIntervalSince(selected))
        }
    }

    /// Padded around the data rather than anchored at zero: a 5 lb step on a 30 lb lift is the
    /// whole story, and a 0-based axis would flatten it into a straight line.
    private var yDomain: ClosedRange<Double> {
        let weights = points.map(\.topWeight)
        let low = weights.min() ?? 0
        let high = weights.max() ?? 1
        let pad = max((high - low) * 0.25, 5)
        return max(0, low - pad)...(high + pad)
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Top set") {
                    if let point = selectedPoint ?? points.last {
                        Text("\(point.topWeight.clean) \(unit) × \(point.repsAtTopWeight)")
                            .font(Theme.rounded(12, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                }

                Chart(points) { point in
                    // A line, not an area. Top-set weight is a *level*, not a magnitude — an area
                    // fill implies "amount accumulated from zero", and pairing it with the tight
                    // y-domain below would be the classic truncated-area lie.
                    LineMark(
                        x: .value("Date", point.date),
                        y: .value("Weight", point.topWeight)
                    )
                    .foregroundStyle(ChartStyle.series)
                    .lineStyle(StrokeStyle(lineWidth: ChartStyle.lineWidth, lineCap: .round))
                    // Stepped, because that's literally what double progression does to the weight:
                    // it holds, then jumps. Monotone curves would invent a gradual climb.
                    .interpolationMethod(.stepEnd)

                    PointMark(
                        x: .value("Date", point.date),
                        y: .value("Weight", point.topWeight)
                    )
                    .foregroundStyle(ChartStyle.series)
                    .symbolSize(ChartStyle.pointSize)

                    if let point = selectedPoint {
                        RuleMark(x: .value("Date", point.date))
                            .foregroundStyle(ChartStyle.grid)
                            .lineStyle(StrokeStyle(lineWidth: 1))
                    }
                }
                .chartXSelection(value: $selected)
                // Zoom to the data, so a 5 lb step is visible rather than a flat line hugging the
                // top of a 0-based axis. Safe here precisely *because* there's no area fill.
                .chartYScale(domain: yDomain)
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(ChartStyle.grid)
                        AxisValueLabel {
                            if let weight = value.as(Double.self) {
                                Text(weight.clean)
                                    .font(Theme.rounded(10, weight: .medium))
                                    .foregroundStyle(ChartStyle.axisLabel)
                            }
                        }
                    }
                }
                .chartXAxis {
                    // Fewer ticks, and inset from the edges: a tick sitting on the right edge has
                    // its label centred on the boundary and gets clipped to "J".
                    AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .font(Theme.rounded(10, weight: .medium))
                            .foregroundStyle(ChartStyle.axisLabel)
                    }
                }
                .chartPlotStyle { $0.padding(.horizontal, 10) }
                .frame(height: ChartStyle.plotHeight)
            }
        }
    }
}
