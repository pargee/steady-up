import XCTest

/// The picker presents workouts, not weekdays — and picking one still logs for today.
final class WorkoutPickerUITests: XCTestCase {
    func testPickerShowsWorkoutsAndBadgesToday() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-resetHistory"]
        app.launch()

        app.buttons["chooseDayButton"].tap()
        XCTAssertTrue(app.navigationBars["Choose a workout"].waitForExistence(timeout: 5),
                     "Picker should be titled by workout, not day")
        XCTAssertTrue(app.staticTexts["Today's workout"].exists,
                     "The scheduled workout should be badged 'Today's workout'")

        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "50-workout-picker"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
