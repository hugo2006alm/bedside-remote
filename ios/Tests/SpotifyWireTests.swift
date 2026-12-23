import Foundation
import XCTest
@testable import BedsideRemote

final class SpotifyWireTests: XCTestCase {
    let route = "12345678-1234-1234-1234-123456789abc"
    func body() -> String {
        """
        {"version":1,"target":{"routeId":"\(route)","playback":{"title":"Synthetic track","artist":"Synthetic artist","paused":true,"capabilities":["playPause","previous","next","seek"],"timeline":{"position":20,"duration":100,"min":10,"max":90}}}}
        """
    }

    func testExactEnvelopeAndCapabilities() throws {
        let target = try XCTUnwrap(SpotifyTarget.decode(Data(body().utf8)))
        XCTAssertEqual(target.routeId, route)
        XCTAssertTrue(target.playback.admits("playPause", nil))
        XCTAssertTrue(target.playback.admits("seek", 10))
        XCTAssertTrue(target.playback.admits("seek", 90))
        XCTAssertFalse(target.playback.admits("seek", 9.99))
        XCTAssertFalse(target.playback.admits("seek", 100))
        XCTAssertFalse(target.playback.admits("seek", .nan))
        XCTAssertFalse(target.playback.admits("next", 20))
        XCTAssertFalse(target.playback.admits("shuffle", nil))
        XCTAssertNil(try SpotifyTarget.decode(Data(#"{"version":1,"target":null}"#.utf8)))
    }

    func testMalformedAndUnknownRoutesFailClosed() throws {
        let cases = [
            body().replacingOccurrences(of: route, with: route.uppercased()),
            body().replacingOccurrences(of: route, with: "00000000-0000-0000-0000-000000000000"),
            body().replacingOccurrences(of: #""seek""#, with: #""seek","seek""#),
            body().replacingOccurrences(of: #""seek""#, with: #""repeat""#),
            body().replacingOccurrences(of: #""max":90"#, with: #""max":110"#),
            body().replacingOccurrences(of: #""paused":true"#, with: #""paused":"true""#),
            body().replacingOccurrences(of: #""position":20"#, with: #""position":true"#),
            body().replacingOccurrences(of: #""min":10"#, with: #""min":90"#),
            body().replacingOccurrences(of: #""title":"Synthetic track""#, with: #""title":"Synthetic track","sessionId":"raw""#),
            body().replacingOccurrences(of: #""timeline":{"position":20,"duration":100,"min":10,"max":90}"#, with: #""timeline":null"#),
            "{}",
            body() + String(repeating: " ", count: 4096)
        ]
        for item in cases { XCTAssertThrowsError(try SpotifyTarget.decode(Data(item.utf8)), item) }
    }

    func testOptionalTimelineAndUnavailableCapabilities() throws {
        let input = body().replacingOccurrences(of: #""playPause","previous","next","seek""#, with: #""playPause""#)
            .replacingOccurrences(of: #""timeline":{"position":20,"duration":100,"min":10,"max":90}"#, with: #""timeline":null"#)
        let player = try XCTUnwrap(SpotifyTarget.decode(Data(input.utf8))).playback
        XCTAssertNil(player.timeline)
        XCTAssertTrue(player.admits("playPause", nil))
        XCTAssertFalse(player.admits("next", nil))
        XCTAssertFalse(player.admits("seek", 20))
    }

    func testGestureRevokedOnComputerVisibilityOrRevisionChanges() {
        let a = SpotifyBinding(revision: UUID(), deviceId: "A", routeId: route)
        let b = SpotifyBinding(revision: UUID(), deviceId: "A", routeId: route)
        XCTAssertTrue(a.admits(current: a, selectedDevice: "A", fresh: true, visibleAndConnected: true))
        XCTAssertFalse(a.admits(current: b, selectedDevice: "A", fresh: true, visibleAndConnected: true))
        XCTAssertFalse(a.admits(current: a, selectedDevice: "B", fresh: true, visibleAndConnected: true))
        XCTAssertFalse(a.admits(current: a, selectedDevice: "A", fresh: false, visibleAndConnected: true))
        XCTAssertFalse(a.admits(current: a, selectedDevice: "A", fresh: true, visibleAndConnected: false))
        XCTAssertFalse(a.admits(current: nil, selectedDevice: "A", fresh: true, visibleAndConnected: true))
        XCTAssertFalse(BrowserWireAdmission.allowsDispatch("spotify.commandFor", pending: false))
        XCTAssertTrue(BrowserWireAdmission.allowsDispatch("spotify.commandFor", pending: true))
    }

    func testForegroundFollowNeverOverridesInteractionOrManualPin() {
        func surface(_ current: ContextRemoteSurface, _ following: Bool, _ verified: Bool, _ blocked: Bool, _ connected: Bool = true) -> ContextRemoteSurface {
            SpotifyFollowPolicy.surface(current: current, following: following, verifiedSpotify: verified, blocked: blocked, connected: connected)
        }
        XCTAssertEqual(surface(.universal, true, true, false), .spotify)
        XCTAssertEqual(surface(.universal, true, true, true), .universal)
        XCTAssertEqual(surface(.spotify, true, false, true), .spotify)
        XCTAssertEqual(surface(.spotify, true, false, false), .universal)
        XCTAssertEqual(surface(.browser, false, true, false), .browser)
        XCTAssertEqual(surface(.spotify, false, false, false), .spotify)
        XCTAssertEqual(surface(.spotify, false, true, true, false), .universal)
    }
}
