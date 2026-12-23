import XCTest

final class PracticeGuideUITests: XCTestCase {
    private func openSettings(_ app: XCUIApplication) {
        app.buttons["remote-more"].tap()
        let settings = app.buttons["remote-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        for _ in 0..<4 where !settings.isHittable { app.scrollViews["remote-more-options"].swipeUp() }
        XCTAssertTrue(settings.isHittable)
        settings.tap()
    }

    private func openPractice(_ app: XCUIApplication) {
        openSettings(app)
        let form = app.descendants(matching: .any)["remote-settings-form"].firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        let replay = app.buttons["guide-replay"]
        for _ in 0..<6 where !replay.isHittable { form.swipeUp() }
        XCTAssertTrue(replay.isHittable)
        replay.tap()
    }

    func testSkipDoesNotBlockPairingAndReplayStartsOver() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "disconnected"]
        app.launch()
        XCTAssertTrue(app.buttons["Pair a computer"].waitForExistence(timeout: 5))
        openPractice(app)
        app.buttons["guide-next"].tap()
        app.buttons["Skip"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Pair a computer"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["guide-invitation"].exists)
        openPractice(app)
        XCTAssertTrue(app.staticTexts["Move the pointer"].exists)
    }

    func testPracticeOnlyChangesItsOwnScreenAndPlayer() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "key-studio", "--capture-input"]
        app.launch()
        openPractice(app)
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
