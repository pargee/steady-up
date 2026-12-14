import XCTest

/// Drives the app inside the simulator. Runs headless — no host mouse, no window focus stealing.
///
/// Everything binds to accessibility identifiers rather than visible text: the guided run is
/// presented over the workout list, so labels like "Hard" and "Resume" exist more than once in
/// the hierarchy.
final class GuidedRunUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        // Start from a clean slate: the Progress suite generates demo history into the same
        // simulator store, which would turn our first-timer into a trained lifter and change
        // every recommendation this suite asserts on.
        // -prefillLoads puts a working weight on each set: without it the (correct) zero-load
        // guard refuses to start the guided run and these tests never reach what they're testing.
        // testGuidedRunRefusesToStartWithNoLoad deliberately launches WITHOUT it.
        app.launchArguments = ["-resetHistory", "-prefillLoads"]
        app.launch()
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// A previous test may have left a workout in progress — Start is (correctly) blocked until
    /// it's resumed or discarded.
    private func clearUnfinishedSession() {
        let discard = app.buttons["discardSessionButton"]
        guard discard.waitForExistence(timeout: 3) else { return }
        discard.tap()

        let confirm = app.buttons["confirmDiscardSessionButton"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "Discard confirmation never appeared")
        confirm.tap()
        XCTAssertTrue(
            discard.waitForNonExistence(timeout: 5),
            "Unfinished session survived the discard"
        )
    }

    private func startGuidedMondayRun() {
        clearUnfinishedSession()

        let chooseDay = app.buttons["chooseDayButton"]
        XCTAssertTrue(chooseDay.waitForExistence(timeout: 10), "Today screen never appeared")
        chooseDay.tap()

        let monday = app.buttons["workout-mon"]
        XCTAssertTrue(monday.waitForExistence(timeout: 5), "Day picker never appeared")
        monday.tap()

        let start = app.buttons["startWorkoutButton"]
        XCTAssertTrue(start.waitForExistence(timeout: 5), "Start button missing")
        XCTAssertTrue(start.isEnabled, "Start button unexpectedly disabled")
        start.tap()

        let guided = app.buttons["startGuidedButton"]
        XCTAssertTrue(guided.waitForExistence(timeout: 5), "Guided button missing")
        guided.tap()

        XCTAssertTrue(
            app.staticTexts["guidedCaption"].waitForExistence(timeout: 5),
            "Guided screen never appeared"
        )
    }

    /// You must not be able to start a guided run with no weight on the bar — the timer would
    /// happily count you through eight reps of an imaginary dumbbell.
    func testGuidedRunRefusesToStartWithNoLoad() throws {
        // Relaunch WITHOUT -prefillLoads: a genuine first-ever session, every load at zero.
        app.terminate()
        app.launchArguments = ["-resetHistory"]
        app.launch()

        clearUnfinishedSession()
        app.buttons["chooseDayButton"].tap()
        app.buttons["workout-mon"].tap()
        app.buttons["startWorkoutButton"].tap()

        let guided = app.buttons["startGuidedButton"]
        XCTAssertTrue(guided.waitForExistence(timeout: 5))
        XCTAssertFalse(guided.isEnabled, "Started a guided run with no weight set")
        XCTAssertTrue(
            app.staticTexts["missingLoadWarning"].exists,
            "Must say WHICH exercise still needs a load"
        )
        snap("16-blocked-no-load")

        // Dial a load in and it unblocks.
        let plus = app.buttons["quickLoad-plus"].firstMatch
        XCTAssertTrue(plus.exists, "No quick load stepper")
        for _ in 0..<6 { plus.tap() }   // 0 -> 30 lb
    }

    /// The whole point: it counts reps at tempo with no screen touches.
    func testGuidedRunCountsRepsAtTempo() throws {
        startGuidedMondayRun()
        snap("01-count-in")

        // Bench press starts at the TOP (arms locked out), so the first half is the eccentric —
        // and this movement calls it "LOWER", not "DOWN". A curl would start with "CURL".
        let caption = app.staticTexts["guidedCaption"]
        let down = expectation(for: NSPredicate(format: "label == %@", "LOWER"), evaluatedWith: caption)
        wait(for: [down], timeout: 10)
        snap("02-down-phase")

        let repLabel = app.staticTexts["guidedRepLabel"]
        XCTAssertTrue(repLabel.exists, "No rep counter")
        XCTAssertEqual(repLabel.label, "Rep 1/8", "Should open on rep 1 of the planned 8")

        // 4s down, then 2s up — the lifting half must arrive on its own, untouched.
        let up = expectation(for: NSPredicate(format: "label == %@", "PRESS"), evaluatedWith: caption)
        wait(for: [up], timeout: 12)
        snap("03-up-phase")

        // ...and it should roll into rep 2 by itself.
        let rep2 = expectation(for: NSPredicate(format: "label == %@", "Rep 2/8"), evaluatedWith: repLabel)
        wait(for: [rep2], timeout: 20)
        snap("04-rep-2")
    }

    /// A unilateral move must visibly hand you from one side to the other.
    /// Tuesday Express opens on the Bulgarian Split Squat — dial it to a single rep per side so
    /// the switch arrives in seconds rather than after a full 8-rep set.
    func testUnilateralShowsSwitchSidesScreen() throws {
        clearUnfinishedSession()

        app.buttons["chooseDayButton"].tap()
        let tuesday = app.buttons["workout-tue"]
        XCTAssertTrue(tuesday.waitForExistence(timeout: 5))
        tuesday.tap()

        // Express, so the split squat is first.
        let express = app.buttons["variant-express"]
        XCTAssertTrue(express.waitForExistence(timeout: 5), "No Express toggle")
        express.tap()
        app.buttons["startWorkoutButton"].tap()

        // 8 reps -> 1.
        let minus = app.buttons["quickReps-minus"].firstMatch
        XCTAssertTrue(minus.waitForExistence(timeout: 5), "No reps stepper on the set row")
        for _ in 0..<7 { minus.tap() }

        app.buttons["startGuidedButton"].tap()

        let repLabel = app.staticTexts["guidedRepLabel"]
        XCTAssertTrue(repLabel.waitForExistence(timeout: 10), "Guided run never started")
        XCTAssertEqual(repLabel.label, "Rep 1/1", "Should be driving the single rep we dialled in")
        XCTAssertTrue(app.staticTexts["LEFT"].exists, "A unilateral set must open on a named side")
        snap("09-unilateral-left")

        // After the last rep on the left, it must hand over to the right.
        let switchSides = app.staticTexts["Now the right"]
        XCTAssertTrue(switchSides.waitForExistence(timeout: 20), "Never showed the side switch")
        snap("10-switch-sides")

        XCTAssertTrue(
            app.staticTexts["RIGHT"].waitForExistence(timeout: 20),
            "Never started the right side"
        )
        snap("11-unilateral-right")
    }

    /// The turnaround in the stretch shows HOLD with the ring at empty — no second countdown
    /// competing for attention at the bottom of a rep.
    ///
    /// The hold is only 1s, which a predicate expectation (polling ~1s) will skip straight over —
    /// so poll tightly and capture the state the instant we're inside it.
    func testHoldShowsNoCountdown() throws {
        startGuidedMondayRun()

        let caption = app.staticTexts["guidedCaption"]
        var sawHold = false
        var countVisibleDuringHold = true

        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            if caption.exists, caption.label == "HOLD" {
                sawHold = true
                countVisibleDuringHold = app.staticTexts["guidedCount"].exists
                snap("13-hold-drained")
                break
            }
        }

        XCTAssertTrue(sawHold, "Never entered the turnaround hold at the bottom of the rep")
        XCTAssertFalse(
            countVisibleDuringHold,
            "A hold must not show a countdown — that's the thing that was competing with the rep"
        )
    }

    /// The rep counter must survive the reset between reps. Hiding it made the whole stack jump
    /// every rep — the ring visibly shifted position mid-set.
    func testLayoutDoesNotShiftBetweenReps() throws {
        startGuidedMondayRun()

        let caption = app.staticTexts["guidedCaption"]
        let repLabel = app.staticTexts["guidedRepLabel"]

        // Frame of the ring caption while a rep is running.
        let down = expectation(for: NSPredicate(format: "label == %@", "LOWER"), evaluatedWith: caption)
        wait(for: [down], timeout: 12)
        let framePreReset = caption.frame
        XCTAssertTrue(repLabel.exists, "No rep counter during the rep")

        // Catch the reset between rep 1 and rep 2.
        var sawReset = false
        let deadline = Date().addingTimeInterval(25)
        while Date() < deadline {
            if caption.exists, caption.label == "RESET" {
                sawReset = true
                XCTAssertTrue(repLabel.exists, "The rep counter vanished during the reset")
                XCTAssertEqual(
                    caption.frame.origin.y, framePreReset.origin.y, accuracy: 1,
                    "The ring moved between the rep and the reset — the layout is shifting"
                )
                snap("14-reset-no-shift")
                break
            }
        }
        XCTAssertTrue(sawReset, "Never saw the reset between reps")
    }

    /// The coaching line has to actually reach the screen — the engine is worthless if the app
    /// still just shows you a number and leaves the bookkeeping to you.
    func testRecommendationReachesTheLoggingScreen() throws {
        clearUnfinishedSession()

        app.buttons["chooseDayButton"].tap()
        app.buttons["workout-mon"].tap()
        app.buttons["startWorkoutButton"].tap()

        let headline = app.staticTexts["recommendationHeadline"].firstMatch
        XCTAssertTrue(headline.waitForExistence(timeout: 5), "No recommendation on the logging screen")

        // Fresh store: every exercise is a first-timer, so it must tell us to calibrate.
        XCTAssertEqual(headline.label, "Calibrate")
        XCTAssertTrue(
            app.staticTexts["recommendationNote"].firstMatch.label.contains("reps in reserve"),
            "Calibration must tell you to leave reps in reserve"
        )
        snap("15-recommendation-calibrate")
    }

    /// The gap is where you log — so the difficulty buttons must be ON SCREEN while you're catching
    /// your breath, not below the fold where you never see them.
    func testDifficultyIsVisibleWithoutScrollingDuringRest() throws {
        startGuidedMondayRun()

        // Get into a gap fast.
        let repLabel = app.staticTexts["guidedRepLabel"]
        let rep2 = expectation(for: NSPredicate(format: "label == %@", "Rep 2/8"), evaluatedWith: repLabel)
        wait(for: [rep2], timeout: 25)

        app.buttons["guidedEndSetButton"].tap()
        let logIt = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Log the")).firstMatch
        XCTAssertTrue(logIt.waitForExistence(timeout: 5), "End Set should ask what actually happened")
        logIt.tap()

        let hard = app.buttons["gapDifficulty-hard"]
        XCTAssertTrue(hard.waitForExistence(timeout: 5), "No difficulty buttons in the gap")
        XCTAssertTrue(
            hard.isHittable,
            "The difficulty tap is off-screen during rest — the one thing you're meant to do while catching your breath"
        )
        snap("17-gap-difficulty-visible")
    }

    /// Pause has to work mid-rep, and actually stop the clock.
    func testPauseFreezesTheSet() throws {
        startGuidedMondayRun()

        let caption = app.staticTexts["guidedCaption"]
        let down = expectation(for: NSPredicate(format: "label == %@", "LOWER"), evaluatedWith: caption)
        wait(for: [down], timeout: 10)

        app.buttons["guidedPauseButton"].tap()
        XCTAssertTrue(app.staticTexts["Paused"].waitForExistence(timeout: 3), "No paused indicator")
        snap("05-paused")

        // The countdown must not move while paused.
        let count = app.staticTexts["guidedCount"]
        let frozen = count.label
        Thread.sleep(forTimeInterval: 3)
        XCTAssertEqual(count.label, frozen, "The clock kept running while paused")

        app.buttons["guidedPauseButton"].tap()
        XCTAssertTrue(
            app.staticTexts["Paused"].waitForNonExistence(timeout: 3),
            "Still showing paused after resume"
        )
        snap("06-resumed")
    }

    /// Ending a set early drops into the gap — where the log card is waiting — and must log the
    /// reps actually completed, not the reps that were planned.
    func testEndingSetEarlyLogsRealRepsAndShowsGap() throws {
        startGuidedMondayRun()

        // Let exactly one rep land, then bail: the "I couldn't get the last reps" path.
        let repLabel = app.staticTexts["guidedRepLabel"]
        let rep2 = expectation(for: NSPredicate(format: "label == %@", "Rep 2/8"), evaluatedWith: repLabel)
        wait(for: [rep2], timeout: 25)

        // End Set now ASKS what happened — "log the reps I did" vs "skip, I didn't do it" — because
        // two buttons both meaning "stop" was ambiguous.
        app.buttons["guidedEndSetButton"].tap()
        let logIt = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Log the")).firstMatch
        XCTAssertTrue(logIt.waitForExistence(timeout: 5), "End Set should ask what actually happened")
        logIt.tap()

        XCTAssertTrue(
            app.staticTexts["guidedGapTitle"].waitForExistence(timeout: 5),
            "Never entered a gap after the set"
        )
        snap("07-gap-with-log-card")

        // The set just finished must be loggable right here.
        XCTAssertTrue(app.staticTexts["Just done"].exists, "No log card in the gap")
        XCTAssertTrue(app.staticTexts["How hard was it?"].exists, "No difficulty prompt")

        // It must log the ONE rep I actually completed, not the 8 that were planned.
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "1 reps")).firstMatch.exists,
            "Ending early logged the planned reps instead of the reps actually completed"
        )

        // One tap is the whole interaction.
        let hard = app.buttons["gapDifficulty-hard"]
        XCTAssertTrue(hard.exists, "Difficulty buttons missing from the gap")
        hard.tap()
        snap("08-logged-hard")

        // And it must tell me what to get ready for.
        XCTAssertTrue(app.staticTexts["NEXT UP"].exists, "No next-up preview")

        // I must be able to set the load for the NEXT set while I'm resting — otherwise the
        // guided run would drive whatever weight happened to be prefilled.
        let loadUp = app.buttons["nextUpLoad-plus"].firstMatch
        XCTAssertTrue(loadUp.exists, "Can't set the load for the next set from the gap")
        loadUp.tap()
        loadUp.tap()
        snap("12-next-up-load-set")
    }
}
