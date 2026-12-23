import SwiftUI
import UIKit

/// The listening desk: a graphite contact plate with a brass spindle. The artwork also
/// identifies the gesture surface; it has no gestures or accessibility focus of its own.
enum Desk {
    static let paper = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 10/255.0, green: 10/255.0, blue: 11/255.0, alpha: 1) : UIColor(red: 0.96, green: 0.95, blue: 0.91, alpha: 1)
    })
    static let ink = Color(red: 16/255.0, green: 17/255.0, blue: 17/255.0)
    static let pearl = Color(red: 238/255.0, green: 237/255.0, blue: 229/255.0)
    static let edge = Color(red: 0.105, green: 0.108, blue: 0.11)
    static let signal = Color(red: 228/255.0, green: 198/255.0, blue: 145/255.0)
    static let dock = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.095, green: 0.097, blue: 0.1, alpha: 1) : UIColor(red: 0.98, green: 0.97, blue: 0.94, alpha: 1)
    })
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 228/255.0, green: 198/255.0, blue: 145/255.0, alpha: 1) : UIColor(red: 0.36, green: 0.27, blue: 0.12, alpha: 1)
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
                etching.stroke(Path(ellipseIn: ring), with: .color(metal.opacity(index.isMultiple(of: 5) ? 0.17 : 0.075)), lineWidth: 0.65)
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
