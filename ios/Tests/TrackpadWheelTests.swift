import XCTest
@testable import BedsideRemote

final class TrackpadWheelTests: XCTestCase {
    func testCapturedPadCanNeverSendToNewOrUnselectedComputer() {
        let first = TrackpadTarget(deviceID: "first")
        XCTAssertTrue(first.matches("first"))
        XCTAssertFalse(first.matches("second"))
        XCTAssertFalse(first.matches(nil))
        XCTAssertFalse(TrackpadTarget(deviceID: nil).matches(nil))
    }

    func testCancelledTrackpadContactCannotCompleteOrMoveOnReenabledSurface() {
        var contacts = TrackpadContacts<Int>()
        XCTAssertTrue(contacts.begin([1]))
        XCTAssertFalse(contacts.begin([2]))
        XCTAssertTrue(contacts.containsAny([1, 2]))
        contacts.cancel()
        XCTAssertFalse(contacts.containsAny([1, 2]))
        XCTAssertFalse(contacts.end([1]))
        XCTAssertTrue(contacts.begin([3]))
        XCTAssertFalse(contacts.containsAny([2]))
        XCTAssertFalse(contacts.end([2]))
        XCTAssertTrue(contacts.end([3]))
        XCTAssertTrue(contacts.active.isEmpty)
    }

    func testWindowsDirectionAndOppositeOption() {
        for inverted in [false, true] {
            var wheel = TrackpadWheel()
            XCTAssertEqual(wheel.take(10, sensitivity: 1.5, inverted: inverted), inverted ? -75 : 75)
            XCTAssertEqual(wheel.take(-10, sensitivity: 1.5, inverted: inverted), inverted ? 75 : -75)
            XCTAssertEqual(wheel.take(0, sensitivity: 1.5, inverted: inverted), 0)
        }
    }

    func testFractionsAccumulateAndLargeMovementsStayInsideProtocol() {
        for inverted in [false, true] {
            var wheel = TrackpadWheel()
            XCTAssertEqual(wheel.take(0.125, sensitivity: 1, inverted: inverted), 0)
            XCTAssertEqual(wheel.take(0.125, sensitivity: 1, inverted: inverted), inverted ? -1 : 1)
            XCTAssertEqual(wheel.take(800, sensitivity: 3, inverted: inverted), inverted ? -1200 : 1200)
        }
    }
}
