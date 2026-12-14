import XCTest

/// Charts are worthless if they don't render, and an empty chart proves nothing — so these run
/// against generated history (DEBUG-only, behind a launch argument).
final class ProgressUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoHistory"]
        app.launch()
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openProgress() {
        let tab = app.tabBars.buttons["Progress"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "No Progress tab")
        tab.tap()
    }

    func testProgressTabShowsChartsForRealHistory() throws {
        openProgress()

        XCTAssertTrue(
            app.staticTexts["WEEKLY VOLUME"].waitForExistence(timeout: 10),
            "No weekly volume chart"
        )
        XCTAssertTrue(app.staticTexts["SETS BY MUSCLE"].exists, "No per-muscle breakdown")
        XCTAssertTrue(app.staticTexts["BY EXERCISE"].exists, "No way into a single exercise")

        // The empty state must be gone — history exists.
        XCTAssertFalse(app.staticTexts["Nothing to show yet"].exists)
        snap("20-progress-tab")
    }

    /// The per-exercise view is where double progression becomes visible: the staircase.
    func testExerciseTrendShowsWeightClimbAndRecords() throws {
        openProgress()

        let bench = app.buttons.containing(
            NSPredicate(format: "label CONTAINS %@", "Flat DB Bench Press")
        ).firstMatch
        XCTAssertTrue(bench.waitForExistence(timeout: 10), "Bench press missing from trained exercises")
        bench.tap()

        XCTAssertTrue(app.staticTexts["TOP SET"].waitForExistence(timeout: 5), "No top-set trend")
        XCTAssertTrue(app.staticTexts["PERSONAL RECORDS"].exists, "No PRs")
        XCTAssertTrue(app.staticTexts["EVERY SESSION"].exists, "No table view of the numbers")

        // The recommendation rides along — the chart is history, this is the decision.
        XCTAssertTrue(app.staticTexts["recommendationHeadline"].firstMatch.exists, "No recommendation")
        snap("21-exercise-trend")
    }
}
