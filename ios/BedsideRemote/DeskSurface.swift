import SwiftUI
import UIKit

/// The listening desk: a graphite contact plate with a brass spindle. The artwork also
/// identifies the gesture surface; it has no gestures or accessibility focus of its own.
enum Desk {
    static let paper = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.045, green: 0.049, blue: 0.051, alpha: 1) : UIColor(red: 0.96, green: 0.95, blue: 0.91, alpha: 1)
    })
    static let ink = Color(red: 0.125, green: 0.125, blue: 0.12)
    static let pearl = Color(red: 0.98, green: 0.97, blue: 0.91)
    static let edge = Color(red: 0.15, green: 0.15, blue: 0.145)
    static let signal = Color(red: 0.91, green: 0.78, blue: 0.55)
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.91, green: 0.78, blue: 0.55, alpha: 1) : UIColor(red: 0.36, green: 0.27, blue: 0.12, alpha: 1)
    })
}

struct Platter: View {
    let connected: Bool
    var body: some View {
        Canvas { context, size in
            let radius = max(size.width, size.height) * 0.84
            let center = CGPoint(x: size.width * 0.63, y: size.height * 0.52)
            var etching = context
            etching.translateBy(x: center.x, y: center.y)
            etching.rotate(by: .degrees(-23))
            let metal = connected ? Desk.signal : Desk.pearl
            for index in 1...40 {
                let x = radius * CGFloat(index) / 40
                let y = x * 0.63
                let ring = CGRect(x: -x, y: -y, width: 2 * x, height: 2 * y)
                etching.stroke(Path(ellipseIn: ring), with: .color(metal.opacity(index.isMultiple(of: 5) ? 0.24 : 0.12)), lineWidth: 0.65)
            }
            etching.fill(Path(ellipseIn: CGRect(x: -4, y: -4, width: 8, height: 8)), with: .color(metal))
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
