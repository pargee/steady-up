import XCTest

/// History has to survive being *edited* — that's the whole point of it being editable — and the
/// calendar has to render a real month, not an empty grid.
final class HistoryUITests: XCTestCase {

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

    private func openHistory() {
        let tab = app.tabBars.buttons["History"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "No History tab")
        tab.tap()
    }

    func testCalendarRendersTrainedAndMissedDays() throws {
        openHistory()

        let mode = app.segmentedControls["history-mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5), "No list/calendar toggle")
        mode.buttons["Calendar"].tap()

        // A trained day is a tappable cell; demo history guarantees at least one.
        let trainedDay = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'calendar-day-'")
        ).firstMatch
        XCTAssertTrue(trainedDay.waitForExistence(timeout: 5), "Calendar shows no trained days")

        // The legend is what makes the shading readable at all.
        XCTAssertTrue(app.staticTexts["Trained"].exists)
        XCTAssertTrue(app.staticTexts["Rest"].exists)
        snap("30-history-calendar")

        // The month filter scopes the calendar, and a tapped day opens that session.
        trainedDay.tap()
        XCTAssertTrue(
            app.staticTexts["Tap any set to correct it."].waitForExistence(timeout: 5),
            "A calendar day should open its session"
        )
        snap("31-session-from-calendar")
    }

    /// The correction path end to end: change a logged weight and see it stick.
    func testEditingALoggedSetChangesIt() throws {
        openHistory()

        let firstSession = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'sets'")
        ).firstMatch
        XCTAssertTrue(firstSession.waitForExistence(timeout: 5), "No sessions in history")
        firstSession.tap()

        // A *loaded* set: a bodyweight row doesn't render a weight at all, so changing one would be
        // invisible here even though it saved correctly.
        let setRow = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH 'logged-set-' AND label CONTAINS[c] 'lb'")
        ).firstMatch
        XCTAssertTrue(setRow.waitForExistence(timeout: 5), "No loaded sets to edit")
        let before = setRow.label
        let rowID = setRow.identifier
        setRow.tap()

        let plus = app.buttons["edit-weight-plus"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "No weight stepper in the edit sheet")
        snap("32-edit-set-sheet")
        plus.tap()

        app.buttons["save-set-edit"].tap()

        // The same row must come back changed — otherwise the edit was cosmetic.
        let updated = app.buttons[rowID]
        XCTAssertTrue(updated.waitForExistence(timeout: 5))
        XCTAssertNotEqual(updated.label, before, "The corrected weight didn't stick")
        snap("33-after-edit")
    }
}
