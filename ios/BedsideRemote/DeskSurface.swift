import SwiftUI
import UIKit

/// The listening desk: a quiet paper panel and an ink turntable. The artwork also
/// identifies the gesture surface; it has no gestures or accessibility focus of its own.
enum Desk {
    static let paper = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.06, green: 0.10, blue: 0.12, alpha: 1) : UIColor(red: 0.96, green: 0.95, blue: 0.91, alpha: 1)
    })
    static let ink = Color(red: 0.075, green: 0.16, blue: 0.18)
    static let pearl = Color(red: 0.98, green: 0.97, blue: 0.91)
    static let signal = Color(red: 0.85, green: 0.94, blue: 0.63)
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.74, green: 0.86, blue: 0.55, alpha: 1) : UIColor(red: 0.18, green: 0.35, blue: 0.24, alpha: 1)
    })
}

struct Platter: View {
    let connected: Bool
    var body: some View {
        Canvas { context, size in
            let side = min(size.width * 1.1, size.height * 1.33)
            let center = CGPoint(x: size.width * 0.78, y: size.height * 0.38)
            let groove = connected ? Desk.signal : Desk.pearl
            for index in 0..<18 {
                let radius = side * (0.12 + CGFloat(index) * 0.018)
                let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                context.stroke(Path(ellipseIn: circle), with: .color(groove.opacity(index % 5 == 0 ? 0.27 : 0.11)), lineWidth: index % 5 == 0 ? 1.3 : 0.8)
            }
            context.fill(Path(ellipseIn: CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8)), with: .color(groove))
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct PanelHeading: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(.title, design: .serif).weight(.medium)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
    }
}
