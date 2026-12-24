import XCTest

final class PracticeGuideUITests: XCTestCase {
    private func assertCommandCount(_ app: XCUIApplication, _ count: Int) {
        let probe = app.buttons["remote-apps"]
        XCTAssertTrue(probe.waitForExistence(timeout: 5))
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Captured commands: \(count)"), object: probe)
        XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 5), .completed)
    }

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
        app.launchArguments = ["--preview-state", "disconnected", "--reset-practice-guide", "--count-commands"]
        app.launch()
        assertCommandCount(app, 0)
        let pairing = app.buttons["Pair a computer"]
        let invitation = app.buttons["guide-invitation"]
        XCTAssertTrue(pairing.waitForExistence(timeout: 5))
        XCTAssertTrue(invitation.waitForExistence(timeout: 5))
        invitation.tap()
        XCTAssertTrue(app.staticTexts["Move the pointer"].waitForExistence(timeout: 5))
        app.buttons["guide-next"].tap()
        XCTAssertTrue(app.staticTexts["Write with your phone"].waitForExistence(timeout: 5))
        app.buttons["Skip"].tap()
        // The sheet and its dismissal callback can finish after the pairing row reappears.
        let skipped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: invitation)
        XCTAssertEqual(XCTWaiter.wait(for: [skipped], timeout: 5), .completed)
        let pairReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: pairing)
        XCTAssertEqual(XCTWaiter.wait(for: [pairReady], timeout: 5), .completed)
        XCTAssertFalse(invitation.exists)
        assertCommandCount(app, 0)
        app.terminate()
        app.launchArguments = ["--preview-state", "disconnected", "--count-commands"]
        app.launch()
        assertCommandCount(app, 0)
        XCTAssertTrue(pairing.waitForExistence(timeout: 5))
        XCTAssertFalse(invitation.exists, "Skipping persists across process relaunch without blocking pairing.")
        openPractice(app)
        XCTAssertTrue(app.staticTexts["Move the pointer"].waitForExistence(timeout: 5))
    }

    func testOptionalConnectionHelpShowsRecoveryTopicsAndSendsNoCommands() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "key-studio", "--capture-input", "--count-commands"]
        app.launch()
        assertCommandCount(app, 0)
        // Positive control: preview click reaches send but deliberately produces no notice.
        app.buttons["Left click"].tap()
        assertCommandCount(app, 1)
        XCTAssertFalse(app.staticTexts["remote-notice"].exists)
        openSettings(app)
        let form = app.descendants(matching: .any)["remote-settings-form"].firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        let help = app.descendants(matching: .any)["connection-help"].firstMatch
        for _ in 0..<6 where !help.isHittable { form.swipeUp() }
        XCTAssertTrue(help.isHittable)
        help.tap()
        XCTAssertTrue(app.navigationBars["Connection and access"].waitForExistence(timeout: 5))
        let page = app.descendants(matching: .any)["connection-help-page"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        for title in ["Pair safely", "Offline or reconnecting", "Authorization revoked", "Playback controls unavailable"] {
            let heading = app.staticTexts[title]
            for _ in 0..<6 where !heading.isHittable { page.swipeUp() }
            XCTAssertTrue(heading.isHittable, "Missing accessible help topic: \(title)")
        }
        let fallback = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "More → Touch Bar")).firstMatch
        for _ in 0..<4 where !fallback.isHittable { page.swipeUp() }
        XCTAssertTrue(fallback.isHittable)
        app.navigationBars["Connection and access"].buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["remote-apps"].waitForExistence(timeout: 5))
        assertCommandCount(app, 1)
        XCTAssertFalse(app.staticTexts["remote-notice"].exists)
    }

    func testPracticeOnlyChangesItsOwnScreenAndPlayer() {
        let app = XCUIApplication()
        app.launchArguments = ["--preview-state", "key-studio", "--capture-input", "--count-commands"]
        app.launch()
        assertCommandCount(app, 0)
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
        let settings = app.navigationBars["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        let done = settings.buttons["Done"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: done)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed)
        done.tap()
        assertCommandCount(app, 0)
        XCTAssertFalse(app.staticTexts["remote-notice"].exists)
    }
}
