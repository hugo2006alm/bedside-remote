import Foundation
import XCTest
@testable import BedsideRemote

final class BrowserTargetTests: XCTestCase {
    let route = "12345678-1234-1234-1234-123456789abc"
    func body(route: String, extra: String = "") -> Data {
        Data("""
        {"version":1,"target":{"sessionId":"peer:1","routeId":"\(route)","playback":{"platform":"netflix","tabId":1,"title":"Episode","paused":true,"position":1,"duration":2,"ended":false,"capabilities":["seek"]}}\(extra)}
        """.utf8)
    }

    func testBoundedCoherentEnvelopeAndOpaqueRoute() throws {
        let result = try XCTUnwrap(BrowserTarget.decode(body(route: route)))
        XCTAssertEqual(result.routeId, route)
        XCTAssertEqual(result.sessionId, "peer:1")
        XCTAssertEqual(result.playback.capabilities, ["seek"])
        XCTAssertNil(try BrowserTarget.decode(Data("{\"version\":1,\"target\":null}".utf8)))
        XCTAssertThrowsError(try BrowserTarget.decode(body(route: route.uppercased())))
        XCTAssertThrowsError(try BrowserTarget.decode(body(route: "00000000-0000-0000-0000-000000000000")))
        XCTAssertThrowsError(try BrowserTarget.decode(body(route: route, extra: ",\"extra\":true")))
        XCTAssertThrowsError(try BrowserTarget.decode(body(route: route) + Data(repeating: 32, count: 4096)))
        XCTAssertThrowsError(try BrowserTarget.decode(Data("{\"version\":1}".utf8)))
    }

    func testRelativeTargetIsOptInStrictAndNetflixOnly() throws {
        let v1 = String(decoding: body(route: route), as: UTF8.self)
        let v2 = v1.replacingOccurrences(of: #""version":1,"#, with: #""version":2,"#)
            .replacingOccurrences(of: #","playback":"#, with: #","relativeSeek":true,"playback":"#)
        let versionTwo = Data(v2.utf8)
        XCTAssertThrowsError(try BrowserTarget.decode(versionTwo))
        XCTAssertThrowsError(try BrowserTarget.decode(Data(v1.utf8), expectedVersion: 2))
        XCTAssertTrue(try XCTUnwrap(BrowserTarget.decode(versionTwo, expectedVersion: 2)).relativeSeek == true)
        XCTAssertNil(try BrowserTarget.decode(Data(#"{"version":2,"target":null}"#.utf8), expectedVersion: 2))
        for malformed in [
            v2.replacingOccurrences(of: #","relativeSeek":true"#, with: ""),
            v2.replacingOccurrences(of: #""relativeSeek":true"#, with: #""relativeSeek":null"#),
            v2.replacingOccurrences(of: #""relativeSeek":true"#, with: #""relativeSeek":"true""#),
            v2.replacingOccurrences(of: #""relativeSeek":true"#, with: #""relativeSeek":1"#),
            v2.replacingOccurrences(of: #""netflix""#, with: #""youtube""#),
            v2.replacingOccurrences(of: #""seek""#, with: #""playPause""#),
        ] {
            XCTAssertThrowsError(try BrowserTarget.decode(Data(malformed.utf8), expectedVersion: 2))
        }
        let unsupported = v2.replacingOccurrences(of: #""relativeSeek":true"#, with: #""relativeSeek":false"#)
        XCTAssertEqual(try BrowserTarget.decode(Data(unsupported.utf8), expectedVersion: 2)?.relativeSeek, false)
        XCTAssertNil(try BrowserTarget.decode(Data(v1.utf8))?.relativeSeek)
    }

    func testNetflixStepUsesTheCapturedOfferWithoutAbsoluteFallback() throws {
        let player = try XCTUnwrap(BrowserTarget.decode(body(route: route))).playback
        let legacy = BrowserBinding(revision: UUID(), sessionId: "peer:1", routeId: route)
        let ready = BrowserBinding(revision: UUID(), sessionId: "peer:1", routeId: route, relativeSeek: true)
        let unsupported = BrowserBinding(revision: UUID(), sessionId: "peer:1", routeId: route, relativeSeek: false)
        let back = try XCTUnwrap(BrowserStep.make(forward: false, playback: player, binding: ready))
        XCTAssertEqual(back.command, "seekBack10")
        XCTAssertNil(back.position)
        let forward = try XCTUnwrap(BrowserStep.make(forward: true, playback: player, binding: ready))
        XCTAssertEqual(forward.command, "seekForward10")
        XCTAssertNil(forward.position)
        XCTAssertNil(BrowserStep.make(forward: true, playback: player, binding: unsupported))
        XCTAssertEqual(BrowserStep.make(forward: false, playback: player, binding: legacy)?.command, "seek")
        XCTAssertEqual(BrowserStep.make(forward: false, playback: player, binding: legacy)?.position, 0)
        XCTAssertEqual(BrowserStep.make(forward: true, playback: player, binding: legacy)?.position, 2)
        XCTAssertFalse(ready.admits(current: unsupported, selectedSession: "peer:1", guarded: true, fresh: true, visibleAndConnected: true))
        let youtube = Snapshot.Playback(platform: "youtube", title: "Video", paused: false,
                                       position: 15, duration: 100, capabilities: ["seek"], error: nil)
        XCTAssertEqual(BrowserStep.make(forward: true, playback: youtube, binding: unsupported)?.position, 25)
    }

    func testRouteModeNeverDowngradesAnIncompleteRelativeOffer() {
        XCTAssertEqual(BrowserMode.negotiate(["guardedBrowserV1", "relativeSeekV1"]).targetVersion, 2)
        XCTAssertEqual(BrowserMode.negotiate(["guardedBrowserV1"]).targetVersion, 1)
        XCTAssertEqual(BrowserMode.negotiate(["relativeSeekV1"]), .unknown)
        XCTAssertEqual(BrowserMode.negotiate(["unrelated"]), .legacy)
    }

    func testCatalogNegotiationAndQueueAdmission() throws {
        let valid = #"{"version":1,"controls":["guardedBrowserV1"],"apps":[]}"#
        XCTAssertEqual(try Catalog.decode(Data(valid.utf8)).controls, ["guardedBrowserV1"])
        XCTAssertEqual(try Catalog.decode(Data(valid.replacingOccurrences(of: "guardedBrowserV1", with: "futureControl").utf8)).controls, ["futureControl"])
        XCTAssertThrowsError(try Catalog.decode(Data(valid.replacingOccurrences(of: #""guardedBrowserV1""#, with: "true").utf8)))
        XCTAssertThrowsError(try Catalog.decode(Data(valid.replacingOccurrences(of: #""guardedBrowserV1""#, with: #""guardedBrowserV1","guardedBrowserV1""#).utf8)))
        XCTAssertThrowsError(try Catalog.decode(Data(valid.replacingOccurrences(of: "[]", with: #"[{"appId":"youtube","name":"YouTube","kind":"invalid"}]"#).utf8)))
        XCTAssertThrowsError(try Catalog.decode(Data(valid.utf8) + Data(repeating: 32, count: 65536)))
        XCTAssertFalse(BrowserWireAdmission.allowsDispatch("browser.select", pending: false))
        XCTAssertFalse(BrowserWireAdmission.allowsDispatch("browser.commandFor", pending: false))
        XCTAssertTrue(BrowserWireAdmission.allowsDispatch("browser.commandFor", pending: true))
        XCTAssertTrue(BrowserWireAdmission.allowsDispatch("input.pointer", pending: false))
        XCTAssertTrue(BrowserWireAdmission.rejectsRawRelativeSeek("media.command", command: "seekForward"))
        XCTAssertTrue(BrowserWireAdmission.rejectsRawRelativeSeek("media.command", command: "seekBackward"))
        XCTAssertFalse(BrowserWireAdmission.rejectsRawRelativeSeek("media.command", command: "playPause"))
    }

    func testCatalogPreservesBrowserAndInstalledKindsForAllKnownApps() throws {
        let body = #"{"version":1,"controls":[],"apps":[{"appId":"youtube","name":"YouTube","kind":"browser"},{"appId":"netflix","name":"Netflix","kind":"browser"},{"appId":"spotify","name":"Spotify","kind":"app"},{"appId":"stremio","name":"Stremio","kind":"app"},{"appId":"vlc","name":"VLC","kind":"app"}]}"#
        let catalog = try Catalog.decode(Data(body.utf8))
        XCTAssertEqual(catalog.apps.map(\.appId), ["youtube", "netflix", "spotify", "stremio", "vlc"])
        XCTAssertEqual(catalog.apps.map(\.kind), [.browser, .browser, .app, .app, .app])
        XCTAssertEqual(catalog.apps.map { $0.kind.displayLabel }, ["Browser", "Browser", "App", "App", "App"])
        XCTAssertEqual(catalog.apps.map { $0.kind.accessibilityLabel }, ["Browser destination", "Browser destination", "Installed app", "Installed app", "Installed app"])
        let installed = try Catalog.decode(Data(body.replacingOccurrences(of: #""name":"Netflix","kind":"browser""#, with: #""name":"Netflix","kind":"app""#).utf8))
        XCTAssertEqual(installed.apps.map(\.kind), [.browser, .app, .app, .app, .app])
        // Missing, malformed, unknown or duplicate targets must not produce selectable rows.
        XCTAssertThrowsError(try Catalog.decode(Data(body.replacingOccurrences(of: #","kind":"browser""#, with: "").utf8)))
        XCTAssertThrowsError(try Catalog.decode(Data(body.replacingOccurrences(of: #""kind":"browser""#, with: #""kind":true"#).utf8)))
        XCTAssertThrowsError(try Catalog.decode(Data(body.replacingOccurrences(of: #""appId":"vlc""#, with: #""appId":"spotify""#).utf8)))
        XCTAssertThrowsError(try Catalog.decode(Data(body.replacingOccurrences(of: #""appId":"vlc""#, with: #""appId":"other""#).utf8)))
    }

    func testCatalogLaunchSelectionRequiresCurrentDeviceAndUnchangedRow() {
        let browser = Catalog.App(appId: "netflix", name: "Netflix", kind: .browser)
        let installed = Catalog.App(appId: "netflix", name: "Netflix", kind: .app)
        let catalog = Catalog(version: 1, controls: [], apps: [browser])
        let selection = AppLaunchSelection(deviceID: "A", app: browser)
        XCTAssertTrue(selection.admits(selectedDeviceID: "A", connected: true, catalog: catalog))
        XCTAssertFalse(selection.admits(selectedDeviceID: "B", connected: true, catalog: catalog))
        XCTAssertFalse(selection.admits(selectedDeviceID: "A", connected: false, catalog: catalog))
        XCTAssertFalse(selection.admits(selectedDeviceID: "A", connected: true, catalog: nil))
        XCTAssertFalse(selection.admits(selectedDeviceID: "A", connected: true, catalog: Catalog(version: 1, controls: [], apps: [])))
        XCTAssertFalse(selection.admits(selectedDeviceID: "A", connected: true, catalog: Catalog(version: 1, controls: [], apps: [installed])))
        XCTAssertFalse(AppLaunchSelection(deviceID: nil, app: browser).admits(selectedDeviceID: nil, connected: true, catalog: catalog))
    }

    func testTargetMustMatchSelectedSocketPlayback() throws {
        let target = try XCTUnwrap(BrowserTarget.decode(body(route: route)))
        XCTAssertTrue(target.matches(selectedSession: "peer:1", selectedPlayback: target.playback))
        XCTAssertFalse(target.matches(selectedSession: "peer:2", selectedPlayback: target.playback))
        var changed = target.playback
        changed.tabId = 2
        XCTAssertFalse(target.matches(selectedSession: "peer:1", selectedPlayback: changed))
        XCTAssertFalse(target.matches(selectedSession: "peer:1", selectedPlayback: nil))
        let duplicate = String(decoding: body(route: route), as: UTF8.self).replacingOccurrences(of: #""seek""#, with: #""seek","seek""#)
        XCTAssertThrowsError(try BrowserTarget.decode(Data(duplicate.utf8)))
    }

    func testRenderTicketRevokesEvenIfRouteReturns() {
        let a = BrowserBinding(revision: UUID(), sessionId: "peer:1", routeId: route)
        let replacement = BrowserBinding(revision: UUID(), sessionId: "peer:1", routeId: route)
        XCTAssertNotEqual(a, replacement)
        XCTAssertTrue(a.admits(current: a, selectedSession: "peer:1", guarded: true, fresh: true, visibleAndConnected: true))
        XCTAssertFalse(a.admits(current: replacement, selectedSession: "peer:1", guarded: true, fresh: true, visibleAndConnected: true))
        XCTAssertFalse(a.admits(current: a, selectedSession: "peer:2", guarded: true, fresh: true, visibleAndConnected: true))
        XCTAssertFalse(a.admits(current: a, selectedSession: "peer:1", guarded: true, fresh: false, visibleAndConnected: true))
        XCTAssertFalse(a.admits(current: a, selectedSession: "peer:1", guarded: true, fresh: true, visibleAndConnected: false))
        XCTAssertFalse(a.admits(current: a, selectedSession: "peer:1", guarded: false, fresh: true, visibleAndConnected: true))
        let legacy = BrowserBinding(revision: UUID(), sessionId: "peer:1", routeId: nil)
        XCTAssertFalse(legacy.admits(current: legacy, selectedSession: "peer:1", guarded: true, fresh: true, visibleAndConnected: true))
        XCTAssertTrue(legacy.admits(current: legacy, selectedSession: "peer:1", guarded: false, fresh: false, visibleAndConnected: true))
    }
}
