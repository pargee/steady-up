import SwiftData
import SwiftUI

@main
struct WorkoutTrackerApp: App {
    /// Built once, up front, so a store failure is loud rather than a silently empty app.
    let container: ModelContainer

    @Environment(\.scenePhase) private var scenePhase

    init() {
        do {
            container = try ModelContainer(for: AppSchema.schema)
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .task {
                    SeedImporter.importIfNeeded(context: container.mainContext)
                    // Reminders are rebuilt from the schedule on every launch: a seed bump can change
                    // which days are training days, and a stale weekly trigger would nag on a rest day.
                    await NotificationService.rescheduleTrainingDays(context: container.mainContext)
                    #if DEBUG
                    // Only ever behind explicit launch arguments — see DemoHistory.
                    if DemoHistory.resetRequested {
                        DemoHistory.resetHistory(context: container.mainContext)
                    }
                    if DemoHistory.isRequested {
                        DemoHistory.generate(context: container.mainContext)
                    }
                    #endif
                    await relinkRecentWatchWorkouts()
                }
                .onChange(of: scenePhase) { _, phase in
                    // A Watch workout can take a few minutes to sync wrist→iPhone, so the link
                    // attempted the instant you tap Finish often finds nothing and we fall back to an
                    // estimate. Retrying every time the app comes forward quietly upgrades those
                    // sessions to the real heart rate once Health has it — no button to remember.
                    guard phase == .active else { return }
                    Task { await relinkRecentWatchWorkouts() }
                }
        }
        .modelContainer(container)
    }

    /// Scoped to the last few days: a Watch workout that hasn't synced by then never will, and a
    /// bounded sweep keeps this cheap enough to run on every foreground.
    @MainActor
    private func relinkRecentWatchWorkouts() async {
        guard HealthKitService.shared.canWriteWorkouts else { return }
        let cutoff = Calendar.current.date(byAdding: .day, value: -3, to: Date())
        await HealthKitService.shared.linkWatchWorkouts(since: cutoff, context: container.mainContext)
    }
}

/// Single source of truth for the entities in the store.
enum AppSchema {
    static let models: [any PersistentModel.Type] = [
        Exercise.self,
        Routine.self,
        RoutineExercise.self,
        WeeklySchedule.self,
        DayTemplate.self,
        WorkoutSession.self,
        SetLog.self,
        ProgressionState.self,
        CardioActivity.self,
        ProgressPhoto.self,
    ]

    static let schema = Schema(models)
}

extension ModelContainer {
    /// In-memory container for previews, seeded from the bundled JSON.
    @MainActor
    static var preview: ModelContainer {
        let container = try! ModelContainer(
            for: AppSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        SeedImporter.importIfNeeded(context: container.mainContext)
        return container
    }
}
