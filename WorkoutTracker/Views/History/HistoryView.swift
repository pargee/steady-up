import SwiftData
import SwiftUI

struct HistoryView: View {
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query private var schedules: [WeeklySchedule]
    @Environment(\.modelContext) private var context

    @State private var mode: Mode = .list
    /// nil = every month. Scopes both views, so switching mode keeps you where you were.
    @State private var monthFilter: Date?

    enum Mode: String, CaseIterable {
        case list = "List"
        case calendar = "Calendar"
    }

    private var completed: [WorkoutSession] { sessions.filter(\.isComplete) }

    private var calendar: Calendar { Calendar.current }

    private func startOfMonth(_ date: Date) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    /// Every month that has history, newest first — plus the current month, which is where you are
    /// even if you haven't trained yet.
    private var availableMonths: [Date] {
        var months = Set(completed.map { startOfMonth($0.date) })
        months.insert(startOfMonth(Date()))
        return months.sorted(by: >)
    }

    private var visibleMonths: [Date] {
        guard let monthFilter else { return availableMonths }
        return [monthFilter]
    }

    private func sessions(in month: Date) -> [WorkoutSession] {
        completed
            .filter { startOfMonth($0.date) == month }
            .sorted { $0.date > $1.date }
    }

    private func sessionsByDay(in month: Date) -> [Date: [WorkoutSession]] {
        Dictionary(grouping: sessions(in: month)) { calendar.startOfDay(for: $0.date) }
    }

    /// The weekdays you flagged as workout days — the only ones a missed day is measured against.
    /// Bonus and rest days are never "missed".
    private var scheduledWeekdays: Set<Weekday> {
        guard let schedule = schedules.first else { return [] }
        return schedule.workoutWeekdays
    }

    var body: some View {
        NavigationStack {
            Group {
                if completed.isEmpty {
                    ContentUnavailableView(
                        "No workouts yet",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Finish a session and it'll show up here.")
                    )
                } else {
                    ScrollView {
                        VStack(spacing: Theme.gutter) {
                            filterBar

                            switch mode {
                            case .list:
                                ForEach(visibleMonths.filter { !sessions(in: $0).isEmpty }, id: \.self) { month in
                                    monthList(month)
                                }
                            case .calendar:
                                ForEach(visibleMonths, id: \.self) { month in
                                    CalendarMonthCard(
                                        month: month,
                                        statuses: TrainingCalendar.statuses(
                                            month: month,
                                            sessionsByDay: sessionsByDay(in: month),
                                            scheduledWeekdays: scheduledWeekdays,
                                            today: Date()
                                        ),
                                        sessionsByDay: sessionsByDay(in: month)
                                    )
                                }
                            }
                        }
                        .padding(.horizontal, Theme.gutter)
                        .padding(.bottom, 32)
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle("History")
        }
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Picker("View", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("history-mode")

            Menu {
                Button("All months") { monthFilter = nil }
                Divider()
                ForEach(availableMonths, id: \.self) { month in
                    Button(month.formatted(.dateTime.month(.wide).year())) { monthFilter = month }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(monthFilter?.formatted(.dateTime.month(.abbreviated).year()) ?? "All")
                        .font(Theme.rounded(13, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Theme.card, in: .capsule)
            }
            .accessibilityIdentifier("history-month-filter")
        }
    }

    private func monthList(_ month: Date) -> some View {
        let monthSessions = sessions(in: month)
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: month.formatted(.dateTime.month(.wide).year())) {
                    Text("\(monthSessions.count)")
                        .font(Theme.rounded(12, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 0) {
                    ForEach(Array(monthSessions.enumerated()), id: \.element.id) { index, session in
                        NavigationLink {
                            SessionDetailView(session: session)
                        } label: {
                            SessionRow(session: session)
                        }
                        .buttonStyle(.plain)
                        if index < monthSessions.count - 1 {
                            Divider().overlay(Theme.hairline)
                        }
                    }
                }
            }
        }
    }
}

/// One session, as a row. Used in History and in Today's "Recent".
struct SessionRow: View {
    let session: WorkoutSession

    private var title: String {
        let focus = session.focusLabel.components(separatedBy: " — ").first
        return focus?.isEmpty == false ? focus! : session.routineName
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text(session.date.formatted(.dateTime.day()))
                    .font(Theme.numeral(17, weight: .heavy))
                Text(session.date.formatted(.dateTime.month(.abbreviated)).uppercased())
                    .font(Theme.rounded(9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 38)

            VStack(alignment: .leading, spacing: 3) {
                Text(title.sentenceCasedFocus)
                    .font(Theme.rounded(15, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Pill(text: session.variant.label, tint: Theme.accent)
                    Text("\(session.completedSetCount) sets")
                        .font(Theme.rounded(12, weight: .medium))
                        .foregroundStyle(.secondary)
                    if let duration = session.durationSeconds, duration > 0 {
                        Text("· \(duration / 60) min")
                            .font(Theme.rounded(12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}

#Preview {
    HistoryView().modelContainer(.preview)
}
