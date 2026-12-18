import Foundation
import XCTest
@testable import BedsideRemote

final class ReleaseUpdateTests: XCTestCase {
    private let canonical = "https://github.com/hugo2006alm/bedside-remote/releases/download/v0.5.1-alpha.1/bedside-remote-ios-v0.5.1-alpha.1-arm64-sideload.ipa"

    func testOnlyOffersNewerBuildAndVersionFromOfficialSource() throws {
        let update = try ReleaseUpdates.interpret(feed(), installedVersion: "0.5.0-alpha.1", installedBuild: 39)
        guard case .available(let match) = update else { return XCTFail("Expected official update") }
        XCTAssertEqual(match.version, "v0.5.1-alpha.1")
        XCTAssertEqual(match.build, 40)
        for (version, build) in [("0.5.1-alpha.1", 40), ("0.6.0-alpha.1", 37), ("0.5.0-alpha.1", 41)] {
            if case .available = try ReleaseUpdates.interpret(feed(), installedVersion: version, installedBuild: build) {
                XCTFail("Both version and build must be newer")
            }
        }
    }

    func testRejectsForeignAndMalformedDownload() throws {
        for url in [
            canonical.replacingOccurrences(of: "github.com/", with: "example.com/"),
            canonical.replacingOccurrences(of: "hugo2006alm/", with: "another-owner/"),
            canonical + "?fake=1", canonical + "/",
            canonical.replacingOccurrences(of: "v0.5.1-alpha.1", with: "v0.6.0-alpha.1")
        ] {
            XCTAssertThrowsError(try ReleaseUpdates.interpret(feed(url: url), installedVersion: "0.5.0-alpha.1", installedBuild: 39))
        }
        XCTAssertThrowsError(try ReleaseUpdates.interpret(feed(digest: "not-sha256"), installedVersion: "0.5.0-alpha.1", installedBuild: 39))
    }

    private func feed(url: String? = nil, digest: String = String(repeating: "a", count: 64)) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "apps": [["bundleIdentifier": "com.bedside.remote", "versions": [
                ["version": "0.5.1", "buildVersion": "40", "downloadURL": url ?? canonical, "size": 500_000, "sha256": digest]
            ]]]
        ])
    }
}
