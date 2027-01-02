import XCTest

final class RemoteUITests: XCTestCase {
    private func openMore(_ app: XCUIApplication) {
        let more = app.buttons["remote-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
    }

    private func openOption(_ app: XCUIApplication, _ id: String) {
        openMore(app)
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        for _ in 0..<4 where !button.isHittable { app.scrollViews["remote-more-options"].swipeUp() }
        XCTAssertTrue(button.isHittable)
        button.tap()
    }

    private func revealSetting(_ app: XCUIApplication, _ element: XCUIElement) {
        let form = app.descendants(matching: .any)["remote-settings-form"].firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        for _ in 0..<5 where !element.isHittable { form.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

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
        openOption(app, "remote-settings")
        let toggle = app.switches["invert-vertical-scroll"]
        revealSetting(app, toggle)
        let original = toggle.value as? String
        XCTAssertTrue(original == "0" || original == "1")
        let expected = original == "0" ? "1" : "0"
        tapNativeSwitch(toggle, expect: expected)
        app.terminate()
        app.launch()
        openOption(app, "remote-settings")
        revealSetting(app, toggle)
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
        openOption(app, "remote-advanced-keyboard")
        app.buttons["PC keys"].tap()
        app.buttons["Ctrl"].tap()
        XCTAssertTrue(app.buttons["Ctrl"].isSelected)
        app.buttons["key-lineHome"].tap()
        XCTAssertFalse(app.buttons["Ctrl"].isSelected)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Input received: ctrl+lineHome"].waitForExistence(timeout: 5))
        app.buttons["Dismiss notice"].tap()
        openOption(app, "remote-advanced-keyboard")
        app.buttons["PC keys"].tap()
        app.buttons["key-lineHome"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Input received: lineHome"].waitForExistence(timeout: 5))
    }

    func testOlderAgentRetainsBasicKeysWithoutOfferingUnsupportedOnes() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "idle", "--capture-input"]
        app.launch()
        openOption(app, "remote-advanced-keyboard")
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
        let more = app.buttons["remote-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        let notice = app.staticTexts["remote-notice"]
        XCTAssertTrue(notice.exists)
        XCTAssertLessThan(notice.frame.maxY, more.frame.minY)
        XCTAssertTrue(more.isHittable)
        XCTAssertTrue(app.buttons["Reconnect"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["remote-computer"].firstMatch.exists)
        openOption(app, "remote-settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    }

    func testTouchBarVisibleButInactiveBeforePairing() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "disconnected"]
        app.launch()
        XCTAssertTrue(app.buttons["Pair a computer"].waitForExistence(timeout: 10))
        openMore(app)
        XCTAssertTrue(app.buttons["open-touch-bar"].exists)
        XCTAssertFalse(app.buttons["open-touch-bar"].isEnabled)
    }

    func testWindowsMediaWithoutBrowserNeverOffersGenericSeek() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "touch-bar-idle", "--capture-input"]
        app.launch()
        openOption(app, "open-touch-bar")
        XCTAssertTrue(app.navigationBars["Touch Bar"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["touch-bar-seekForward"].exists)
        XCTAssertFalse(app.buttons["Seek back"].exists)
        let play = app.buttons["touch-bar-playPause"]
        XCTAssertTrue(play.isHittable)
        play.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Action received: media.command/playPause"].waitForExistence(timeout: 5))
        app.buttons["Dismiss notice"].tap()
        openOption(app, "open-touch-bar")
        let navigation = app.buttons["nav-input.navigate-up"]
        if !navigation.isHittable { app.scrollViews["touch-bar-controls"].swipeUp() }
        XCTAssertTrue(navigation.isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Windows media and Windows navigation"
        attachment.lifetime = .keepAlways
        add(attachment)
        navigation.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Action received: input.navigate/up"].waitForExistence(timeout: 5))
    }

    func testNetflixWithoutSeekDoesNotOfferSeekAndKeepsGuardedBrowserNavigation() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "netflix-no-browser-seek", "--capture-input"]
        app.launch()
        XCTAssertTrue(app.buttons["browser-play-pause"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["browser-seek-back"].exists)
        XCTAssertFalse(app.buttons["browser-seek-forward"].exists)
        XCTAssertFalse(app.sliders["browser-position"].exists)
        openOption(app, "open-touch-bar")
        let browserNavigation = app.buttons["nav-browser.navigate-left"]
        for _ in 0..<4 where !browserNavigation.isHittable { app.scrollViews["touch-bar-controls"].swipeUp() }
        XCTAssertTrue(browserNavigation.isHittable)
        browserNavigation.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Action received: browser.navigate/left"].waitForExistence(timeout: 5))
    }

    func testNetflixContextUsesIconOnlyGuardedTransportAndNamedEpisodeActions() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "netflix-actions", "--capture-input"]
        app.launch()
        let seek = app.buttons["browser-seek-forward"]
        XCTAssertTrue(seek.waitForExistence(timeout: 5))
        XCTAssertEqual(seek.label, "Forward ten seconds")
        XCTAssertTrue(app.buttons["browser-seek-back"].exists)
        XCTAssertTrue(app.buttons["browser-play-pause"].exists)
        XCTAssertTrue(app.sliders["browser-position"].exists)
        XCTAssertTrue(app.buttons["browser-skipIntro"].exists)
        XCTAssertTrue(app.buttons["browser-nextEpisode"].exists)
        XCTAssertTrue(app.buttons["browser-audio"].exists)
        XCTAssertFalse(app.buttons["browser-skipRecap"].exists)
        if !seek.isHittable { app.scrollViews["browser-controls"].swipeUp() }
        seek.tap()
        XCTAssertTrue(app.staticTexts["Action received: browser.command/seek"].waitForExistence(timeout: 5))
        app.buttons["remote-touchpad"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Computer trackpad"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["browser-seek-forward"].exists)
    }

    func testQuickSpaceRestoredAlongsideTheNewKeyboard() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "key-studio", "--capture-input"]
        app.launch()
        openOption(app, "remote-advanced-keyboard")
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
        openOption(app, "open-touch-bar")
        // More dismisses before the next sheet is presented in onDismiss.
        // Wait for the actual destination, not the outgoing sheet animation.
        let touchBar = app.navigationBars["Touch Bar"]
        XCTAssertTrue(touchBar.waitForExistence(timeout: 5))
        let done = touchBar.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(done.isHittable)
        done.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: touchBar)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        XCTAssertTrue(trackpad.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(trackpad.frame.height, 85)
    }

    func testAppSelectorOpensAndClosesWithoutIssuingACommand() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "touch-bar-idle", "--capture-input"]
        app.launch()
        app.buttons["remote-apps"].tap()
        XCTAssertTrue(app.navigationBars["Apps"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["browser-seek-forward"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Computer trackpad"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["remote-notice"].exists)
        openOption(app, "Queue")
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Remote"].tap()
        XCTAssertTrue(app.buttons["remote-apps"].waitForExistence(timeout: 5))
    }

    func testCatalogDistinguishesBrowserFallbackAndInstalledAppsAndLaunchesOnlyOnTap() {
        let app = XCUIApplication()
        for mode in ["catalog-browser", "catalog-installed"] {
            app.launchArguments = ["--preview-state", mode, "--capture-input"]
            if mode == "catalog-installed" {
                app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"]
            }
            app.launch()
            let apps = app.buttons["remote-apps"]
            XCTAssertTrue(apps.waitForExistence(timeout: 5))
            apps.tap()
            let sheet = app.navigationBars["Apps"]
            XCTAssertTrue(sheet.waitForExistence(timeout: 5))
            let scroll = app.scrollViews["remote-app-catalog"]
            XCTAssertTrue(scroll.waitForExistence(timeout: 5))
            for (id, name, kind) in [("youtube", "YouTube", "Browser destination"),
                                     ("netflix", "Netflix", mode == "catalog-browser" ? "Browser destination" : "Installed app"),
                                     ("spotify", "Spotify", "Installed app"), ("stremio", "Stremio", "Installed app"),
                                     ("vlc", "VLC", "Installed app")] {
                let row = app.buttons["remote-media-app-\(id)"]
                for _ in 0..<4 where !row.isHittable { scroll.swipeUp() }
                XCTAssertTrue(row.waitForExistence(timeout: 5))
                XCTAssertEqual(row.label, name)
                XCTAssertEqual(row.value as? String, kind)
                XCTAssertTrue(row.isEnabled)
            }
            sheet.buttons["Done"].tap()
            let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
            XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
            XCTAssertTrue(apps.isHittable)
            XCTAssertFalse(app.staticTexts["remote-notice"].exists)
            apps.tap()
            let netflix = app.buttons["remote-media-app-netflix"]
            XCTAssertTrue(netflix.waitForExistence(timeout: 5))
            netflix.tap()
            let notice = app.staticTexts["remote-notice"]
            XCTAssertTrue(notice.waitForExistence(timeout: 5))
            XCTAssertEqual(notice.label, "Action received: app.launch/netflix")
            app.terminate()
        }
    }

    func testMotionAndOpaqueDockPreferencesPersistAcrossRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "idle"]
        app.launch()
        openOption(app, "remote-settings")
        let ambient = app.switches["ambient-animation"]
        let opaque = app.switches["opaque-dock"]
        revealSetting(app, ambient)
        let previousAmbient = ambient.value as? String
        XCTAssertTrue(previousAmbient == "0" || previousAmbient == "1")
        let updatedAmbient = previousAmbient == "0" ? "1" : "0"
        tapNativeSwitch(ambient, expect: updatedAmbient)
        revealSetting(app, opaque)
        let previousOpaque = opaque.value as? String
        XCTAssertTrue(previousOpaque == "0" || previousOpaque == "1")
        let updatedOpaque = previousOpaque == "0" ? "1" : "0"
        tapNativeSwitch(opaque, expect: updatedOpaque)
        app.terminate(); app.launch()
        openOption(app, "remote-settings")
        revealSetting(app, ambient)
        XCTAssertEqual(ambient.value as? String, updatedAmbient)
        tapNativeSwitch(ambient, expect: previousAmbient == "0" ? "0" : "1")
        revealSetting(app, opaque)
        XCTAssertEqual(opaque.value as? String, updatedOpaque)
        tapNativeSwitch(opaque, expect: previousOpaque == "0" ? "0" : "1")
    }

    func testRemoteOpensOnTrackpad() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "disconnected"]
        app.launch()
        let pad = app.descendants(matching: .any)["Computer trackpad"].firstMatch
        XCTAssertTrue(pad.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(pad.frame.height, app.frame.height * 0.55)
        XCTAssertTrue(app.buttons["Pair a computer"].exists)
        XCTAssertFalse(app.navigationBars["Bedside Remote"].exists)
        XCTAssertFalse(app.tabBars.buttons["Queue"].isHittable)
        XCTAssertTrue(app.buttons["remote-apps"].exists)
        openMore(app)
        XCTAssertTrue(app.buttons["Queue"].exists)
        XCTAssertTrue(app.buttons["Devices"].exists)
    }
}
