import XCTest

final class PracticeGuideUITests: XCTestCase {
    func testSkipDoesNotBlockPairingAndReplayStartsOver() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "disconnected"]
        app.launch()
        XCTAssertTrue(app.buttons["Pair a computer"].waitForExistence(timeout: 5))
        app.buttons["remote-settings"].tap()
        app.buttons["guide-replay"].tap()
        app.buttons["guide-next"].tap()
        app.buttons["Skip"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Pair a computer"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["guide-invitation"].exists)
        app.buttons["remote-settings"].tap()
        app.buttons["guide-replay"].tap()
        XCTAssertTrue(app.staticTexts["Move the pointer"].exists)
    }

    func testPracticeOnlyChangesItsOwnScreenAndPlayer() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "key-studio", "--capture-input"]
        app.launch()
        app.buttons["remote-settings"].tap()
        app.buttons["guide-replay"].tap()
        app.buttons["guide-next"].tap()
        let field = app.descendants(matching: .any)["Practice text"].firstMatch
        field.tap()
        field.typeText("Sample")
        app.buttons["Send to practice screen"].tap()
        XCTAssertEqual(app.staticTexts["guide-screen"].label, "Sample")
        app.buttons["guide-next"].tap()
        app.buttons["guide-player"].tap()
        XCTAssertEqual(app.buttons["guide-player"].value as? String, "Paused")
        app.buttons["guide-next"].tap()
        app.buttons["Done"].tap()
        XCTAssertFalse(app.staticTexts["remote-notice"].exists)
    }
}
