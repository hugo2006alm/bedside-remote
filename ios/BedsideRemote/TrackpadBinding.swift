/// Capture when installing the gesture surface, never when the finger lifts. The old
/// surface may still deliver cancellation/release after SwiftUI has changed devices.
struct TrackpadTarget: Hashable {
    let deviceID: String?

    func matches(_ selected: String?) -> Bool {
        deviceID != nil && deviceID == selected
    }
}

/// Converts screen-coordinate movement into Windows wheel units. Only raw
/// two-finger movement goes through this accumulator, never named actions.
struct TrackpadWheel {
    private var remainder = 0.0

    mutating func take(_ dy: Double, sensitivity: Double, inverted: Bool) -> Int {
        remainder += dy * sensitivity * (inverted ? -5 : 5)
        let integral = remainder.rounded(.towardZero)
        remainder -= integral
        return Int(min(1200, max(-1200, integral)))
    }
}
