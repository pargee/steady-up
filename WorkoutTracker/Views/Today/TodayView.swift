import SwiftData
import SwiftUI

struct TodayView: View {
    @Environment(\.modelContext) private var context
    @Query private var schedules: [WeeklySchedule]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]

    /// A workout you picked from the list instead of the one the rotation recommends for today. A
    /// one-off: it changes what you see, logs for the day you do it, and — because it isn't the
    /// recommended one — doesn't advance your place in the rotation. Nil means "show the recommended
    /// workout for today."
    @State private var overrideDayID: UUID?
    @State private var variant: SessionVariant = .full
    @State private var activeSession: WorkoutSession?
    @State private var showingDayPicker = false

    /// Skipped bonus days, persisted as ISO day-stamps so a skip survives relaunch.
    @AppStorage("skippedDays") private var skippedDays: String = ""

    private var schedule: WeeklySchedule? { schedules.first(where: \.isActive) ?? schedules.first }

    /// What the rotation serves today, honouring today's type (workout / bonus / rest).
    private var recommendedDay: DayTemplate? { schedule?.recommended(for: .today) }

    private var day: DayTemplate? {
        if let overrideDayID { return schedule?.dayTemplate(id: overrideDayID) }
        return recommendedDay
    }
    private var routine: Routine? { day?.routine(for: variant) }
    private var isOverridden: Bool { overrideDayID != nil }
    private var recentSessions: [WorkoutSession] { sessions.filter(\.isComplete) }

    /// A session that was started but never finished — the app was killed, or the phone died
    /// mid-set. Without this it would be stranded: invisible to history and unreachable.
    private var unfinishedSession: WorkoutSession? {
        sessions.first { !$0.isDeleted && !$0.isComplete && $0.id != discardingID }
    }

    /// Set the instant Discard is tapped, so the card leaves the hierarchy *before* the delete
    /// happens. Deleting a model that a live view still references is what crashes SwiftData.
    @State private var discardingID: UUID?

    /// Dismissed for this launch only — the underlying stall doesn't go away because you tapped a
    /// button, so it should come back if it's still true tomorrow.
    @State private var deloadDismissed = false

    private var deload: ProgressionEngine.DeloadSuggestion? {
        ProgressionService.deloadSuggestion(context: context)
    }

    /// A workout finished today for the day we're showing. Without this, Today just offered
    /// "Start Workout" again and you couldn't tell whether the session you'd finished had recorded.
    private var completedToday: WorkoutSession? {
        guard !loggingAnother else { return nil }
        return sessions.first { session in
            session.isComplete
                && !session.isDeleted
                && Calendar.current.isDateInToday(session.date)
                && session.focusLabel == (day?.focusLabel ?? "")
        }
    }

    /// Set when you explicitly ask for a second workout, so the hero card comes back.
    @State private var loggingAnother = false

    private func discard(_ session: WorkoutSession) {
        let target = session
        withAnimation { discardingID = target.id }
        // Next runloop: the card is gone, nothing is observing the session, safe to delete.
        DispatchQueue.main.async {
            WorkoutService.discard(target, context: context)
            discardingID = nil
        }
    }

    private var isSkippedToday: Bool {
        guard schedule?.dayType(for: .today) == .bonus, !isOverridden else { return false }
        return skippedDays.contains(Self.todayStamp)
    }

    /// Today is a rest day and you haven't picked a workout to do anyway.
    private var isRestToday: Bool {
        !isOverridden && schedule != nil && schedule?.dayType(for: .today) == .rest
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.gutter) {
                    if let deload, !deloadDismissed {
                        DeloadCard(suggestion: deload) {
                            withAnimation { deloadDismissed = true }
                        }
                    }

                    if let unfinished = unfinishedSession {
                        ResumeSessionCard(
                            title: unfinished.focusLabel.components(separatedBy: " — ").first
                                ?? unfinished.routineName,
                            loggedCount: unfinished.completedSetCount,
                            onResume: { activeSession = unfinished },
                            onDiscard: { discard(unfinished) }
                        )
                    }

                    if let done = completedToday {
                        DayCompleteCard(session: done) {
                            withAnimation { loggingAnother = true }
                        }
                    } else if let day {
                        DayHeroCard(
                            day: day,
                            variant: $variant,
                            routine: routine,
                            isOverridden: isOverridden,
                            isSkipped: isSkippedToday,
                            isBlockedByUnfinished: unfinishedSession != nil,
                            onStart: startWorkout,
                            onSkip: skipToday,
                            onUnskip: unskipToday,
                            onResetOverride: { withAnimation { overrideDayID = nil } }
                        )

                        if let routine, !routine.isEmpty, !isSkippedToday {
                            RoutinePreviewCard(routine: routine)
                        }
                    } else if isRestToday {
                        RestDayCard { showingDayPicker = true }
                    } else {
                        ContentUnavailableView(
                            "No plan yet",
                            systemImage: "calendar.badge.exclamationmark",
                            description: Text("The weekly template hasn't been imported.")
                        )
                        .padding(.top, 40)
                    }

                    WeekStatsCard(sessions: recentSessions)
                    RecentSessionsCard(sessions: Array(recentSessions.prefix(3)))
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 32)
            }
            .background(Theme.background)
            .navigationTitle("Today")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingDayPicker = true
                    } label: {
                        Label("Switch workout", systemImage: "figure.strengthtraining.traditional")
                    }
                    .accessibilityIdentifier("chooseDayButton")
                }
            }
            .sheet(isPresented: $showingDayPicker) {
                DayPickerSheet(schedule: schedule, recommendedID: recommendedDay?.id, selection: $overrideDayID)
                    .presentationDetents([.medium, .large])
            }
            .fullScreenCover(item: $activeSession) { session in
                ActiveWorkoutView(session: session)
            }
        }
    }

    private func startWorkout() {
        guard let routine, let day, !routine.isEmpty else { return }
        // Starting a second workout would strand the first: the resume card only ever surfaces
        // the most recent unfinished session, so the older one becomes unreachable. Force the
        // user to resume or discard it first.
        guard unfinishedSession == nil else { return }
        activeSession = WorkoutService.startSession(
            routine: routine,
            focusLabel: day.focusLabel,
            variant: variant,
            context: context
        )
    }

    private static var todayStamp: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        return formatter.string(from: Date())
    }

    private func skipToday() {
        withAnimation {
            guard !skippedDays.contains(Self.todayStamp) else { return }
            skippedDays += Self.todayStamp + ","
        }
    }

    private func unskipToday() {
        withAnimation {
            skippedDays = skippedDays.replacingOccurrences(of: Self.todayStamp + ",", with: "")
        }
    }
}

#Preview {
    TodayView()
        .modelContainer(.preview)
}
