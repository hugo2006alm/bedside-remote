import XCTest

final class RemoteUITests: XCTestCase {
    func testMultipleAvailableComputersRequireAChoice() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "computer-choice"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Choose which computer to control."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["paired-computer-office"].exists)
        XCTAssertTrue(app.buttons["paired-computer-bedroom"].exists)
        XCTAssertFalse(app.buttons["Reconnect"].exists)
    }

    func testKeyboardFromRemoteSendsOneChordThenAnUnmodifiedKey() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "key-studio", "--capture-input"]
        app.launch()
        app.buttons["Keyboard"].tap()
        app.buttons["PC keys"].tap()
        app.buttons["Ctrl"].tap()
        XCTAssertTrue(app.buttons["Ctrl"].isSelected)
        app.buttons["key-lineHome"].tap()
        XCTAssertFalse(app.buttons["Ctrl"].isSelected)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Input received: ctrl+lineHome"].waitForExistence(timeout: 5))
        app.buttons["Keyboard"].tap()
        app.buttons["PC keys"].tap()
        app.buttons["key-lineHome"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Input received: lineHome"].waitForExistence(timeout: 5))
    }

    func testOlderAgentRetainsBasicKeysWithoutOfferingUnsupportedOnes() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "idle", "--capture-input"]
        app.launch()
        app.buttons["Keyboard"].tap()
        app.buttons["PC keys"].tap()
        XCTAssertFalse(app.buttons["Ctrl"].exists)
        XCTAssertFalse(app.buttons["key-lineHome"].exists)
        XCTAssertTrue(app.buttons["key-enter"].exists)
        app.buttons["key-enter"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Input received: enter"].waitForExistence(timeout: 5))
    }

    func testReconnectNoticeDoesNotCoverSettingsOrRepeatComputerName() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "offline-timeout"]
        app.launch()
        let settings = app.buttons["remote-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        let notice = app.staticTexts["remote-notice"]
        XCTAssertTrue(notice.exists)
        XCTAssertLessThan(settings.frame.maxY, notice.frame.minY)
        XCTAssertTrue(settings.isHittable)
        XCTAssertTrue(app.buttons["Reconnect"].exists)
        XCTAssertFalse(app.buttons["Reconnect to Bedroom PC"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["remote-computer"].firstMatch.exists)
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].exists)
    }

    func testRemoteOpensOnTrackpad() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["Computer trackpad"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Pair a computer"].exists)
        XCTAssertTrue(app.tabBars.buttons["Queue"].exists)
        XCTAssertTrue(app.tabBars.buttons["Devices"].exists)
        XCTAssertFalse(app.tabBars.buttons["Touch"].exists)
    }
}
