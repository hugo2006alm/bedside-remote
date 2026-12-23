import XCTest
@testable import BedsideRemote

final class RemotePresentationPolicyTests: XCTestCase {
    func testDefaultEligibleMotionAndMaterial() {
        let policy = RemotePresentationPolicy()
        XCTAssertTrue(policy.allowAmbient)
        XCTAssertTrue(policy.allowArrival)
        XCTAssertTrue(policy.allowGlass)
    }

    func testEveryVisibilityInteractionAndEnergyGateStopsDecorativeMotion() {
        let cases: [(WritableKeyPath<RemotePresentationPolicy, Bool>, Bool)] = [
            (\.visible, false), (\.active, false), (\.connected, false), (\.eligibleSurface, false),
            (\.modal, true), (\.interacting, true), (\.lowPower, true), (\.reduceMotion, true),
            (\.reduceTransparency, true), (\.highContrast, true)
        ]
        for (path, value) in cases {
            var policy = RemotePresentationPolicy()
            policy[keyPath: path] = value
            XCTAssertFalse(policy.allowAmbient, "Gate: \(path)")
            XCTAssertFalse(policy.allowArrival, "Gate: \(path)")
        }
    }

    func testAmbientOptOutPreservesBriefArrivalAndOpaqueDockPreferencePreservesMotion() {
        var policy = RemotePresentationPolicy(ambientEnabled: false)
        XCTAssertFalse(policy.allowAmbient)
        XCTAssertTrue(policy.allowArrival)
        XCTAssertTrue(policy.allowGlass)
        policy.ambientEnabled = true
        policy.opaqueDock = true
        XCTAssertTrue(policy.allowAmbient)
        XCTAssertTrue(policy.allowArrival)
        XCTAssertFalse(policy.allowGlass)
    }

    func testSystemAccessibilityAlwaysOverridesMaterialPreference() {
        for path in [\RemotePresentationPolicy.reduceTransparency, \.highContrast] {
            var policy = RemotePresentationPolicy(opaqueDock: false)
            policy[keyPath: path] = true
            XCTAssertFalse(policy.allowGlass)
            XCTAssertFalse(policy.allowAmbient)
        }
    }

    func testNoContextMotionWhileSelectingAndNoRetargetOnRecovery() {
        var policy = RemotePresentationPolicy(modal: true, interacting: true)
        XCTAssertFalse(policy.allowAmbient)
        policy.modal = false
        XCTAssertFalse(policy.allowArrival)
        policy.interacting = false
        policy.eligibleSurface = false
        XCTAssertFalse(policy.allowAmbient)
        policy.eligibleSurface = true
        XCTAssertTrue(policy.allowAmbient)
        // This pure presentation policy has no session state, route or command closure.
    }
}
