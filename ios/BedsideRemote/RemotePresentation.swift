import SwiftUI

/// Every animated surface is strictly decorative. Never put a remote command view in
/// a transition: an old target must disappear immediately, independently of motion.
struct ApertureLight: View {
    let ambient: Bool
    let arrival: Bool
    let identity: String

    var body: some View {
        ZStack {
            if ambient { SlowReflection() }
            if arrival { ArrivalReflection().id(identity) }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct SlowReflection: View {
    @State private var advanced = false
    var body: some View {
        GeometryReader { proxy in
            LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: Desk.signal.opacity(0.13), location: 0.48),
                .init(color: Desk.pearl.opacity(0.10), location: 0.52), .init(color: .clear, location: 1)
            ], startPoint: .leading, endPoint: .trailing)
            .frame(width: max(42, proxy.size.width * 0.32), height: proxy.size.height * 1.65)
            .rotationEffect(.degrees(-26))
            .offset(x: proxy.size.width * (advanced ? 1.05 : -0.5), y: -proxy.size.height * 0.32)
            .opacity(advanced ? 0.78 : 0.38)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 6.8).repeatForever(autoreverses: true)) { advanced = true }
        }
    }
}

private struct ArrivalReflection: View {
    @State private var arrived = false
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28).strokeBorder(Desk.signal.opacity(0.65), lineWidth: 1)
            RoundedRectangle(cornerRadius: 28).strokeBorder(Desk.signal.opacity(0.18), lineWidth: 9).blur(radius: 7)
            GeometryReader { proxy in
                ForEach(0..<6) { index in
                    let x = CGFloat(index + 1) / 7
                    Circle().fill(Desk.signal).frame(width: index.isMultiple(of: 3) ? 3 : 2)
                        .position(x: proxy.size.width * x,
                                  y: arrived ? proxy.size.height * 0.05 : proxy.size.height * (0.25 + 0.06 * CGFloat(index)))
                }
            }
        }
        .scaleEffect(arrived ? 1 : 0.86)
        .rotation3DEffect(.degrees(arrived ? 0 : 11), axis: (x: 1, y: 0.2, z: 0), perspective: 0.65)
        .opacity(arrived ? 0 : 0.72)
        .onAppear { withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) { arrived = true } }
    }
}

struct RemoteDockSurface<Top: View, Navigation: View>: View {
    let useGlass: Bool
    let showTarget: Bool
    @ViewBuilder let top: () -> Top
    @ViewBuilder let navigation: () -> Navigation
    @Namespace private var materialNamespace
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if #available(iOS 26.0, *), useGlass {
            // Related floating pieces share a matched-geometry namespace;
            // content, command targets and etched surfaces are not glass.
            GlassEffectContainer(spacing: 8) {
                VStack(spacing: 6) {
                    if showTarget {
                        top().padding(.horizontal, 12).padding(.vertical, 3)
                            .glassEffect(.regular, in: .rect(cornerRadius: 20))
                            .glassEffectID("remote-dock-target", in: materialNamespace)
                    }
                    navigation().padding(4)
                        .glassEffect(.regular, in: .rect(cornerRadius: 23))
                        .glassEffectID("remote-dock-navigation", in: materialNamespace)
                }
            }
        } else {
            VStack(spacing: 2) {
                if showTarget {
                    top().padding(.horizontal, 12).padding(.vertical, 3)
                    Divider()
                }
                navigation().padding(4)
            }
            .background(Desk.dock, in: RoundedRectangle(cornerRadius: 23))
            .overlay {
                RoundedRectangle(cornerRadius: 23).strokeBorder(.secondary.opacity(contrast == .increased ? 0.95 : 0.22))
                    .allowsHitTesting(false)
            }
        }
    }
}

struct RemoteDockLabel: View {
    let title: String
    let symbol: String
    let selected: Bool

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
            // Keep navigation text and semantic labels; only unambiguous transport icons are textless.
            Text(title).font(.caption2.weight(.semibold)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .foregroundStyle(selected ? Desk.accent : .primary)
        .background(selected ? Desk.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            if selected { RoundedRectangle(cornerRadius: 16).strokeBorder(Desk.accent.opacity(0.3)).allowsHitTesting(false) }
        }
        .contentShape(Rectangle())
    }
}

/// Icon-only native transport. Main playback is a dark ceramic tactile key, not a
/// gold fill. No redundant visual captions; the accessible name stays explicit.
struct TransportKey: View {
    let label: String
    let symbol: String
    var primary = false
    var onPressed: (Bool) -> Void = { _ in }
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: primary ? 30 : 24, weight: .semibold))
                .foregroundStyle(primary ? Desk.signal : Desk.pearl)
                .frame(maxWidth: .infinity, minHeight: primary ? 94 : 64)
                .background {
                    if primary {
                        Circle().fill(Desk.edge)
                            .overlay { Circle().strokeBorder(Desk.signal.opacity(0.6), lineWidth: 1) }
                            .shadow(color: .black.opacity(0.6), radius: 8, y: 6)
                            .padding(3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(TransportActionStyle(onPressed: onPressed))
        .accessibilityLabel(label)
    }
}

struct TransportActionStyle: ButtonStyle {
    let onPressed: (Bool) -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage("reduceRemoteMotion") private var reduceRemoteMotion = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(!enabled ? 0.42 : configuration.isPressed ? 0.73 : 1)
            .scaleEffect(configuration.isPressed && !reduced && !reduceRemoteMotion ? 0.96 : 1)
            .animation(reduced || reduceRemoteMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .modifier(TransportPressObservation(pressed: configuration.isPressed, notify: onPressed))
    }
}


/// Capability changes can remove a pressed key without delivering a final
/// isPressed=false event. Release only this observer's reported press.
private struct TransportPressObservation: ViewModifier {
    let pressed: Bool
    let notify: (Bool) -> Void
    @State private var reported = false

    func body(content: Content) -> some View {
        content.onChange(of: pressed, initial: true) { _, value in
            guard reported != value else { return }
            reported = value
            notify(value)
        }.onDisappear {
            if reported { reported = false; notify(false) }
        }
    }
}
