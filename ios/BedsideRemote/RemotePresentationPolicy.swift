/// Presentation policy only. It never grants a media capability or chooses a target.
struct RemotePresentationPolicy: Equatable {
    var visible = true
    var active = true
    var connected = true
    var eligibleSurface = true
    var modal = false
    var interacting = false
    var lowPower = false
    var reduceMotion = false
    var reduceTransparency = false
    var highContrast = false
    var ambientEnabled = true
    var opaqueDock = false

    var allowAmbient: Bool {
        visible && active && connected && eligibleSurface && !modal && !interacting &&
            !lowPower && !reduceMotion && !reduceTransparency && !highContrast && ambientEnabled
    }

    var allowArrival: Bool {
        visible && active && connected && eligibleSurface && !modal && !interacting &&
            !lowPower && !reduceMotion && !reduceTransparency && !highContrast
    }

    var allowGlass: Bool { !reduceTransparency && !highContrast && !opaqueDock }
}
