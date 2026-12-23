import XCTest

final class RemoteUITests: XCTestCase {
    private func tapNativeSwitch(_ toggle: XCUIElement, expect value: String) {
        XCTAssertTrue(toggle.isHittable)
        // The accessibility element may span the complete Form row rather than the
        // physical switch. Tap its trailing native control, not the label.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
        XCTAssertEqual(toggle.value as? String, value)
    }

    func testInvertScrollChoiceSurvivesRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "idle"]
        app.launch()
        app.buttons["remote-settings"].tap()
        let toggle = app.switches["invert-vertical-scroll"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let original = toggle.value as? String
        XCTAssertTrue(original == "0" || original == "1")
        let expected = original == "0" ? "1" : "0"
        tapNativeSwitch(toggle, expect: expected)
        app.terminate()
        app.launch()
        app.buttons["remote-settings"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, expected)
        tapNativeSwitch(toggle, expect: original == "0" ? "0" : "1")
    }

    func testInlineTypingKeepsTheTrackpadAndRequiresExplicitSend() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "touch-bar-idle", "--capture-input"]
        app.launch()
        app.buttons["plate-keyboard"].tap()
        let field = app.descendants(matching: .any)["plate-draft"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("hello")
        let pad = app.descendants(matching: .any)["Computer trackpad"].firstMatch
        XCTAssertTrue(pad.isHittable)
        XCTAssertGreaterThanOrEqual(pad.frame.height, 85)
        pad.tap()
        XCTAssertTrue(app.buttons["plate-send"].isEnabled)
        app.buttons["plate-send"].tap()
        XCTAssertFalse(app.buttons["plate-send"].isEnabled)
        XCTAssertTrue(pad.isHittable)
        app.buttons["plate-keyboard"].tap()
        XCTAssertFalse(field.exists)
    }

    func testUnpairedRemoteCannotOpenTheComposer() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "disconnected"]
        app.launch()
        let keyboard = app.buttons["plate-keyboard"]
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertFalse(keyboard.isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["plate-draft"].firstMatch.exists)
    }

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
        app.buttons["Dismiss notice"].tap()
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

    func testTouchBarVisibleButInactiveBeforePairing() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "disconnected"]
        app.launch()
        XCTAssertTrue(app.buttons["Pair a computer"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["open-touch-bar"].exists)
        XCTAssertFalse(app.buttons["open-touch-bar"].isEnabled)
        XCTAssertFalse(app.buttons["touch-bar-playPause"].isEnabled)
    }

    func testTouchBarKeepsWindowsMediaAndNavigationButNoUnboundSeek() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "touch-bar-idle", "--capture-input"]
        app.launch()
        let play = app.buttons["touch-bar-playPause"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertTrue(play.isHittable)
        XCTAssertFalse(app.buttons["touch-bar-seekForward"].exists)
        XCTAssertFalse(app.buttons["touch-bar-seekBackward"].exists)
        play.tap()
        XCTAssertTrue(app.staticTexts["Action received: media.command/playPause"].waitForExistence(timeout: 5))
        app.buttons["Dismiss notice"].tap()
        app.buttons["open-touch-bar"].tap()
        XCTAssertTrue(app.navigationBars["Touch Bar"].exists)
        XCTAssertFalse(app.buttons["Seek back"].exists)
        XCTAssertFalse(app.buttons["Seek forward"].exists)
        let navigation = app.buttons["nav-input.navigate-up"]
        if !navigation.isHittable { app.scrollViews["touch-bar-controls"].swipeUp() }
        XCTAssertTrue(navigation.isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Touch Bar and Windows navigation"
        attachment.lifetime = .keepAlways
        add(attachment)
        navigation.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Action received: input.navigate/up"].waitForExistence(timeout: 5))
    }

    func testBrowserWithoutSeekDoesNotOfferUnboundSeekAndKeepsNavigation() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "netflix-no-browser-seek", "--capture-input"]
        app.launch()
        let play = app.buttons["touch-bar-playPause"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["touch-bar-seekBackward"].exists)
        XCTAssertFalse(app.buttons["touch-bar-seekForward"].exists)
        XCTAssertFalse(app.buttons["Back ten seconds"].exists)
        XCTAssertFalse(app.buttons["Forward ten seconds"].exists)
        let timeline = app.sliders["Playback position"]
        if timeline.exists { XCTAssertFalse(timeline.isEnabled) }
        app.buttons["open-touch-bar"].tap()
        XCTAssertFalse(app.buttons["Seek back"].exists)
        XCTAssertFalse(app.buttons["Seek forward"].exists)
        let browserNavigation = app.buttons["nav-browser.navigate-left"]
        for _ in 0..<4 where !browserNavigation.isHittable { app.scrollViews["touch-bar-controls"].swipeUp() }
        XCTAssertTrue(browserNavigation.isHittable)
        browserNavigation.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Action received: browser.navigate/left"].waitForExistence(timeout: 5))
    }

    func testQuickSpaceRestoredAlongsideTheNewKeyboard() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "key-studio", "--capture-input"]
        app.launch()
        let keyboard = app.buttons["Keyboard"]
        XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
        if !keyboard.isHittable { app.scrollViews.firstMatch.swipeUp() }
        keyboard.tap()
        app.buttons["key-space"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Input received: space"].waitForExistence(timeout: 5))
    }

    func testCompactLargeTextKeepsTrackpadAndTouchBarReachable() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "touch-bar-idle", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"]
        app.launch()
        let trackpad = app.descendants(matching: .any)["Computer trackpad"].firstMatch
        XCTAssertTrue(trackpad.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(trackpad.frame.height, 85)
        let touchBar = app.buttons["open-touch-bar"]
        if !touchBar.isHittable { app.scrollViews["remote-actions"].swipeUp() }
        XCTAssertTrue(touchBar.isHittable)
        touchBar.tap()
        XCTAssertTrue(app.navigationBars["Touch Bar"].exists)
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
