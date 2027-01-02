import SwiftUI
import UIKit

struct Trackpad: UIViewRepresentable {
    let enabled: Bool
    let supportsDrag: Bool
    let sensitivity: Double
    let invertVerticalScroll: Bool
    let haptics: Bool
    let deviceID: String?
    let onContact: (Bool) -> Void
    let send: (String, [String: Any]) -> Void

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ surface: Surface, context: Context) {
        if surface.deviceID != deviceID || !enabled {
            surface.cancelContact(sendRelease: surface.deviceID == deviceID)
        } else if !supportsDrag {
            surface.endDrag(sendRelease: true)
        }
        surface.deviceID = deviceID
        surface.send = send
        surface.onContact = onContact
        surface.isUserInteractionEnabled = enabled
        surface.supportsDrag = supportsDrag
        surface.sensitivity = sensitivity
        surface.invertVerticalScroll = invertVerticalScroll
        surface.haptics = haptics
    }

    static func dismantleUIView(_ uiView: Surface, coordinator: ()) {
        uiView.cancelContact(sendRelease: true)
    }

    final class Surface: UIView {
        var send: (String, [String: Any]) -> Void = { _, _ in }
        var onContact: (Bool) -> Void = { _ in }
        var supportsDrag = false
        var sensitivity = 1.5
        var invertVerticalScroll = false {
            didSet { if invertVerticalScroll != oldValue { wheel = TrackpadWheel() } }
        }
        var haptics = false
        var deviceID: String?
        private var contacts = TrackpadContacts<UITouch>()
        private var origin = CGPoint.zero
        private var lastCenter = CGPoint.zero
        private var lastTap: (time: TimeInterval, point: CGPoint)?
        private var firstTouchTime: TimeInterval = 0
        private var maximumFingers = 0
        private var moved = false
        private var dragging = false
        private var wheel = TrackpadWheel()
        private var keepAlive: Task<Void, Never>?

        init() {
            super.init(frame: .zero)
            isMultipleTouchEnabled = true
            isAccessibilityElement = true
            accessibilityLabel = "Computer trackpad"
            accessibilityHint = "Tap to click, two fingers to scroll or right-click, double-tap and hold to drag."
            accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: "Right click") { [weak self] _ in self?.click(right: true) ?? false },
                UIAccessibilityCustomAction(name: "Scroll up") { [weak self] _ in self?.accessibleScroll(120) ?? false },
                UIAccessibilityCustomAction(name: "Scroll down") { [weak self] _ in self?.accessibleScroll(-120) ?? false }
            ]
        }

        required init?(coder: NSCoder) { return nil }

        override func accessibilityActivate() -> Bool { click(right: false) }

        private func accessibleScroll(_ delta: Int) -> Bool {
            guard isUserInteractionEnabled else { return false }
            send("input.scroll", ["delta": delta])
            return true
        }

        private func click(right: Bool) -> Bool {
            guard isUserInteractionEnabled else { return false }
            send("input.click", ["button": right ? "right" : "left"])
            if haptics { UISelectionFeedbackGenerator().selectionChanged() }
            return true
        }

        private func center() -> CGPoint {
            let locations = contacts.active.map { $0.location(in: self) }
            let count = CGFloat(locations.count)
            guard count > 0 else { return .zero }
            return CGPoint(x: locations.reduce(0) { $0 + $1.x } / count,
                           y: locations.reduce(0) { $0 + $1.y } / count)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard isUserInteractionEnabled else { return }
            let first = contacts.begin(touches)
            lastCenter = center()
            if first {
                onContact(true)
                origin = lastCenter
                firstTouchTime = touches.first?.timestamp ?? 0
                maximumFingers = 0
                moved = false
                wheel = TrackpadWheel()
            }
            maximumFingers = max(maximumFingers, contacts.active.count)
            if maximumFingers > 1 {
                lastTap = nil
                endDrag(sendRelease: true)
            } else if let tap = lastTap, supportsDrag,
                      firstTouchTime - tap.time < 0.3,
                      hypot(origin.x - tap.point.x, origin.y - tap.point.y) < 36 {
                lastTap = nil
                contacts.consumeDrag()
                dragging = true
                send("input.drag", ["phase": "start", "dx": 0.0, "dy": 0.0])
                keepAlive = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(400))
                        guard let self, self.dragging, !Task.isCancelled else { return }
                        self.send("input.drag", ["phase": "move", "dx": 0.0, "dy": 0.0])
                    }
                }
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard isUserInteractionEnabled, contacts.containsAny(touches) else { return }
            let point = center()
            let dx = Double(point.x - lastCenter.x)
            let dy = Double(point.y - lastCenter.y)
            lastCenter = point
            if hypot(point.x - origin.x, point.y - origin.y) > 7 { moved = true }
            guard moved || dragging else { return }
            if contacts.active.count == 1 && maximumFingers == 1 {
                let movement: [String: Any] = ["dx": min(1000, max(-1000, dx * sensitivity)),
                                                "dy": min(1000, max(-1000, dy * sensitivity))]
                if dragging {
                    send("input.drag", movement.merging(["phase": "move"]) { first, _ in first })
                } else {
                    send("input.pointer", movement)
                }
            } else if contacts.active.count == 2 {
                let delta = wheel.take(dy, sensitivity: sensitivity, inverted: invertVerticalScroll)
                if delta != 0 { send("input.scroll", ["delta": delta]) }
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard isUserInteractionEnabled, contacts.containsAny(touches) else { return }
            let finished = contacts.end(touches)
            lastCenter = center()
            guard finished else { return }
            onContact(false)
            let end = touches.first?.timestamp ?? 0
            if dragging {
                endDrag(sendRelease: true)
            } else if !contacts.beganDrag && !moved && end - firstTouchTime < 0.3 && maximumFingers <= 2 {
                _ = click(right: maximumFingers == 2)
                if maximumFingers == 1 { lastTap = (end, origin) }
            }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard contacts.containsAny(touches) else { return }
            cancelContact(sendRelease: true)
            onContact(false)
        }

        // Called during representable updates/dismantling, not only touch callbacks.
        // The parent resets presentation hold on visibility/device/connection change.
        func cancelContact(sendRelease: Bool) {
            contacts.cancel()
            lastTap = nil
            wheel = TrackpadWheel()
            endDrag(sendRelease: sendRelease)
        }

        func endDrag(sendRelease: Bool) {
            keepAlive?.cancel()
            keepAlive = nil
            guard dragging else { return }
            dragging = false
            if sendRelease { send("input.drag", ["phase": "end", "dx": 0.0, "dy": 0.0]) }
        }
    }
}
