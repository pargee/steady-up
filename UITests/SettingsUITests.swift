import XCTest

final class SettingsUITests: XCTestCase {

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

    func testExportIsReachableAndEnabledWithHistory() throws {
        let tab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "No Settings tab")
        tab.tap()

        let export = app.buttons["exportButton"]
        XCTAssertTrue(export.waitForExistence(timeout: 5), "No export button")
        XCTAssertTrue(export.isEnabled, "Export should be enabled once there's history")
        snap("30-settings-export")

        // Opening the share sheet proves the files were written — it can't present without them.
        export.tap()
        let share = app.otherElements["ActivityListView"]
        XCTAssertTrue(share.waitForExistence(timeout: 10), "Share sheet never appeared — export failed")
        snap("31-share-sheet")
    }
}
