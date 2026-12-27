import SwiftUI

/// A real trackpad, not a keyboard modal. Editing inserts a single composing row below
/// the same gesture view. Only the input affordance captures taps above that view.
struct ContactPlate<Pad: View>: View {
    let connected: Bool
    let computerName: String?
    let sending: Bool
    let canSend: Bool
    let padHeight: CGFloat
    @Binding var editing: Bool
    @Binding var draft: String
    let send: () -> Void
    @ViewBuilder let pad: () -> Pad
    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Desk.ink
                Platter(connected: connected)
                pad()
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { editing.toggle() }
                } label: {
                    Image(systemName: editing ? "keyboard.chevron.compact.down" : "keyboard")
                        .frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(editing ? Desk.signal : Desk.pearl)
                .accessibilityLabel(editing ? "Hide text input" : "Type on computer")
                .accessibilityIdentifier("plate-keyboard")
                .disabled(!connected)
            }
            .frame(height: padHeight)
            if editing {
                Divider().overlay(Desk.pearl.opacity(0.2))
                HStack(spacing: 4) {
                    TextField(computerName.map { "Text for \($0)" } ?? "Text to send", text: $draft, axis: .vertical)
                        .lineLimit(1...2).focused($fieldFocused).onAppear { fieldFocused = true }.tint(Desk.signal)
                        .foregroundStyle(Desk.pearl).padding(.horizontal, 12).frame(minHeight: 44)
                        .background(Desk.ink, in: RoundedRectangle(cornerRadius: 9))
                        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(fieldFocused ? Desk.signal : Desk.pearl.opacity(0.3), lineWidth: fieldFocused ? 2 : 1).allowsHitTesting(false) }
                        .accessibilityLabel(computerName.map { "Text for \($0)" } ?? "Text to send")
                        .accessibilityIdentifier("plate-draft")
                    Button(action: send) {
                        Image(systemName: sending ? "clock" : "arrow.up").font(.body.weight(.semibold))
                            .frame(minWidth: 48, minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(canSend && !sending ? Desk.signal : Desk.pearl.opacity(0.45))
                    .accessibilityLabel(sending ? "Waiting for computer" : "Send text to computer")
                    .accessibilityIdentifier("plate-send").disabled(!canSend || sending)
                }.padding(.horizontal, 6).padding(.vertical, 4)
                if draft.utf16.count > 4096 {
                    Text("Text exceeds the 4096-unit limit.").font(.footnote)
                        .foregroundStyle(Desk.pearl).padding(.horizontal, 12).padding(.bottom, 6)
                }
            }
        }
        .background(Desk.edge)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Desk.pearl.opacity(0.22), lineWidth: 1).allowsHitTesting(false) }
        .onChange(of: editing) { _, open in fieldFocused = open }
        .environment(\.colorScheme, .dark)
    }
}
