import XCTest
@testable import BedsideRemote

final class DeskFocusTests: XCTestCase {
    func testAllowlistAndCompatibility() {
        func read(_ body: String, _ status: Int = 200) -> FocusRead {
            FocusRead.decode(Data(body.utf8), status: status)
        }
        XCTAssertEqual(read(#"{"version":1,"foregroundAppId":"spotify"}"#), .sample(.spotify))
        XCTAssertEqual(read(#"{"version":1,"foregroundAppId":null}"#), .sample(nil))
        XCTAssertEqual(read("", 404), .unsupported)
        for status in [401, 403] { XCTAssertEqual(read("", status), .denied) }
        for body in [#"{"version":1}"#, #"{"version":true,"foregroundAppId":"spotify"}"#,
                     #"{"version":1,"foregroundAppId":"netflix"}"#,
                     #"{"version":9,"foregroundAppId":null}"#,
                     #"{"version":1,"foregroundAppId":"spotify","title":"private"}"#,
                     String(repeating: " ", count: 4097)] {
            XCTAssertEqual(read(body), .retry)
        }
    }

    @MainActor func testLateOldComputerResponseDoesNotChangeNewView() async {
        var selected = "A"
        var published: [DeskFocus?] = []
        await FocusRead.poll(read: {
            selected = "B" // Old PC's response completes after the selection has changed.
            return .sample(.spotify)
        }, valid: { selected == "A" }, publish: { published.append($0) },
        sleep: { _ in XCTFail("Stale result should stop without polling") })
        XCTAssertTrue(published.isEmpty)
    }

    @MainActor func testClearsLastFocusAndRetriesWithoutReplayingOnOldAgents() async {
        var replies: [FocusRead] = [.sample(.spotify), .retry, .retry, .retry, .retry, .sample(nil), .retry, .unsupported]
        var delays: [Int] = []
        var published: [DeskFocus?] = []
        await FocusRead.poll(read: { replies.removeFirst() }, valid: { true },
                             publish: { published.append($0) }, sleep: { delays.append($0) })
        XCTAssertEqual(delays, [1, 2, 4, 8, 8, 1, 2])
        XCTAssertEqual(published, [.spotify, nil, nil, nil, nil, nil, nil, nil])
    }
}
