import SwiftData
import XCTest
@testable import WorkoutTracker

/// The Live Activity's real failure mode isn't a wrong label — it's getting **throttled**.
/// ActivityKit budgets updates, so an app that pushes once a second gets cut off and the island
/// freezes mid-set, which is worse than not shipping it. These tests pin the update policy.
@MainActor
final class LiveActivityTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        container = try ModelContainer(
            for: AppSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = container.mainContext
        SeedImporter.importIfNeeded(context: context, bundle: .main)
    }

    private func mondayGuide() throws -> GuidedSession {
        let schedule = try XCTUnwrap(try context.fetch(FetchDescriptor<WeeklySchedule>()).first)
        let monday = try XCTUnwrap(schedule.day(for: .monday))
        let session = WorkoutService.startSession(
            routine: try XCTUnwrap(monday.routineFull),
            focusLabel: monday.focusLabel,
            variant: .full,
            context: context
        )
        let guide = GuidedSession(session: session, context: context)
        guide.primeForTesting()
        return guide
    }

    /// The countdown ticking must NOT push an update. That's the whole reason the widget gets a
    /// deadline instead of a number.
    func testTheKeyDoesNotChangeAsTheCountdownTicks() throws {
        let guide = try mondayGuide()

        // Sit inside one motion phase (the 4s eccentric) and tick the clock.
        while true {
            if case .rep(_, _, _, .down, let remaining) = guide.phase, remaining >= 3 { break }
            guide.tickForTesting()
        }

        let key = guide.activityKey
        guide.tickForTesting()
        XCTAssertEqual(guide.activityKey, key, "A ticking countdown must not trigger a push")
        guide.tickForTesting()
        XCTAssertEqual(guide.activityKey, key, "Still the same phase — still no push")
    }

    /// One push per set, one per gap, one per side switch. Nothing else.
    func testItPushesOncePerSetAndOncePerGap() throws {
        let guide = try mondayGuide()

        var keys: [String] = []
        for _ in 0..<200 {
            let key = guide.activityKey
            if keys.last != key { keys.append(key) }
            guide.tickForTesting()
        }

        // Reps and motions must NOT push. The beeps already cue DOWN/UP; pushing them costs ~1,300
        // updates a session and gets the island throttled into a freeze.
        XCTAssertFalse(keys.contains { $0.contains("DOWN") }, "Motion changes must not push")
        XCTAssertFalse(keys.contains { $0.contains("HOLD") }, "Motion changes must not push")
        XCTAssertFalse(keys.contains { $0.hasPrefix("rep-") }, "Individual reps must not push")

        // But the cooldown must: that's a genuinely different instruction.
        XCTAssertTrue(keys.contains { $0.hasPrefix("gap-") }, "The rest between sets must push")
        XCTAssertTrue(keys.contains { $0.hasPrefix("set-") }, "A new set must push")

        // ~200s of a real workout should be a handful of pushes.
        XCTAssertLessThan(keys.count, 12, "Too many pushes — the budget would throttle us")
    }

    /// The number that actually matters: pushes across a WHOLE workout. ~45 is safe; the per-motion
    /// version was ~1,300, which is what throttling looks like before it bites.
    func testAWholeWorkoutCostsAboutOnePushPerSet() throws {
        let guide = try mondayGuide()

        var keys: [String] = []
        var ticks = 0
        while !guide.isFinished && ticks < 40_000 {
            let key = guide.activityKey
            if keys.last != key { keys.append(key) }
            guide.tickForTesting()
            ticks += 1
        }

        XCTAssertTrue(guide.isFinished)
        // 21 sets + their gaps + side switches. Comfortably inside any sane budget.
        XCTAssertLessThan(
            keys.count, 120,
            "A 47-minute workout pushed \(keys.count) updates — ActivityKit will throttle this"
        )
        print("[live-activity] \(keys.count) pushes across a full Monday")
    }

    /// The bug you hit: the island didn't change when a set ended and the rest began.
    ///
    /// It was being pushed from the SwiftUI view's `.onChange`. Background the app or lock the
    /// phone and the view stops updating, so nothing fired — and the island froze on whatever it
    /// showed when you left. Which is precisely when the island is all you can see.
    ///
    /// The ENGINE pushes now. This test drives the engine with no view in existence at all: if the
    /// pushes stop, it's back to being view-driven.
    func testTheEngineDrivesTheIslandWithNoViewOnScreen() throws {
        let guide = try mondayGuide()

        var pushes: [String] = []
        guide.onActivityPush = { pushes.append($0) }

        // Tick to the end of the first set and into the cooldown. No view exists here.
        while true {
            if case .gap = guide.phase { break }
            guide.tickForTesting()
        }

        XCTAssertFalse(pushes.isEmpty, "The engine pushed nothing — the island is view-driven again")
        XCTAssertTrue(
            pushes.contains { $0.hasPrefix("gap-") },
            "Going from the set into the cooldown must push, with or without a view on screen"
        )
        XCTAssertTrue(pushes.contains { $0.hasPrefix("set-") }, "The set itself should have pushed")
    }

    /// Pause is a control, not a tick — it must push too, even backgrounded.
    func testControlsPushWithoutAView() throws {
        let guide = try mondayGuide()
        for _ in 0..<5 { guide.tickForTesting() }

        var pushes: [String] = []
        guide.onActivityPush = { pushes.append($0) }

        guide.togglePause()
        XCTAssertTrue(pushes.contains { $0.hasSuffix("-paused") }, "Pause must reach the island")

        guide.togglePause()
        XCTAssertTrue(pushes.count >= 2, "Resume must reach the island too")
    }

    /// The bug: "+30s" during a rest changed the deadline but not the key, so nothing was pushed —
    /// and the island kept counting down to the OLD deadline. The phone and the lock screen
    /// disagreed about how much rest was left.
    func testExtendingARestPushesTheNewDeadline() throws {
        let guide = try mondayGuide()

        // Get into the cooldown.
        while true {
            if case .gap = guide.phase { break }
            guide.tickForTesting()
        }

        let before = guide.activityKey
        let deadlineBefore = try XCTUnwrap(guide.activityState().phaseEndsAt)

        guide.extendGap(by: 30)

        XCTAssertNotEqual(guide.activityKey, before, "+30s must push — the deadline changed")
        let deadlineAfter = try XCTUnwrap(guide.activityState().phaseEndsAt)
        XCTAssertGreaterThan(
            deadlineAfter.timeIntervalSince(deadlineBefore), 25,
            "The island must be told about the extra 30 seconds"
        )
    }

    /// The island must say WHAT it's timing — a bare clock can't distinguish a set from a rest.
    func testTheCompactIslandNamesTheState() throws {
        let guide = try mondayGuide()

        while true {
            if case .rep = guide.phase { break }
            guide.tickForTesting()
        }
        XCTAssertEqual(guide.activityState().compactLabel, "SET 1")

        while true {
            if case .gap = guide.phase { break }
            guide.tickForTesting()
        }
        let cooldown = guide.activityState()
        XCTAssertTrue(
            ["REST", "SWAP", "NEXT"].contains(cooldown.compactLabel),
            "The cooldown must be named, got \(cooldown.compactLabel)"
        )
    }

    /// Pausing has to reach the island: a frozen timer that keeps counting is a lie.
    func testPausingPushes() throws {
        let guide = try mondayGuide()
        for _ in 0..<5 { guide.tickForTesting() }

        let before = guide.activityKey
        guide.togglePause()
        XCTAssertNotEqual(guide.activityKey, before, "Pause must reach the Lock Screen")
        XCTAssertTrue(guide.activityKey.hasSuffix("-paused"))
    }

    /// The state the widget renders: a deadline while running, a frozen number while paused.
    func testStateSendsADeadlineWhileRunningAndANumberWhilePaused() throws {
        let guide = try mondayGuide()
        while true {
            if case .rep = guide.phase { break }
            guide.tickForTesting()
        }

        let running = guide.activityState()
        XCTAssertNotNil(running.phaseEndsAt, "Running: send a deadline the widget can tick locally")
        XCTAssertFalse(running.isPaused)
        XCTAssertEqual(running.totalSets, 21)
        XCTAssertFalse(running.exercise.isEmpty)

        guide.togglePause()
        let paused = guide.activityState()
        XCTAssertNil(paused.phaseEndsAt, "Paused: a live countdown would keep running — send a number")
        XCTAssertGreaterThan(paused.pausedSecondsRemaining, 0)
        XCTAssertTrue(paused.isPaused)
    }

    /// What the island actually says, mid-rep.
    func testStateReadsLikeTheScreenDoes() throws {
        let guide = try mondayGuide()
        while true {
            if case .rep(_, _, _, .down, _) = guide.phase { break }
            guide.tickForTesting()
        }

        let state = guide.activityState()
        // Coarse on purpose — the audio cues DOWN/UP, the island says which SET and how long left.
        // The rep count is deliberately absent: with one push per set it would sit there stale.
        XCTAssertEqual(state.phase, "WORK")
        XCTAssertEqual(state.detail, "Set 1 of 3")
        XCTAssertEqual(state.exercise, "Flat DB Bench Press")
        XCTAssertGreaterThan(state.sessionSecondsRemaining, 0)

        // The deadline runs to the end of the SET, not the end of the 4-second eccentric — a
        // motion-level deadline would need a push per motion.
        let deadline = try XCTUnwrap(state.phaseEndsAt)
        XCTAssertGreaterThan(
            deadline.timeIntervalSinceNow, 20,
            "The island should count down the set, not the current motion"
        )
    }
}
