import SwiftUI

struct RemoteKey: Identifiable {
    let code: String
    let label: String
    var id: String { code }
    init(_ code: String, _ label: String? = nil) { self.code = code; self.label = label ?? code.uppercased() }
}

enum KeyBank: String, CaseIterable, Identifiable, Hashable {
    case navigation = "Navigation", function = "Function", letters = "Letters", numbers = "Number pad", punctuation = "Symbols"
    var id: Self { self }

    var keys: [RemoteKey] {
        switch self {
        case .navigation:
            return [RemoteKey("escape", "Esc"), RemoteKey("tab", "Tab"), RemoteKey("space", "Space"), RemoteKey("enter", "Enter"),
                    RemoteKey("backspace", "Backspace"), RemoteKey("delete", "Delete"), RemoteKey("insert", "Insert"),
                    RemoteKey("lineHome", "Home"), RemoteKey("end", "End"), RemoteKey("pageUp", "Page up"), RemoteKey("pageDown", "Page down"),
                    RemoteKey("left", "Left"), RemoteKey("up", "Up"), RemoteKey("down", "Down"), RemoteKey("right", "Right"),
                    RemoteKey("start", "Start"), RemoteKey("menu", "Menu"), RemoteKey("capsLock", "Caps lock"),
                    RemoteKey("printScreen", "Print screen"), RemoteKey("scrollLock", "Scroll lock"), RemoteKey("pause", "Pause")]
        case .function: return (1...24).map { RemoteKey("f\($0)") }
        case .letters: return Array("abcdefghijklmnopqrstuvwxyz0123456789").map { RemoteKey(String($0)) }
        case .numbers: return [7, 8, 9, 4, 5, 6, 1, 2, 3, 0].map { RemoteKey("num\($0)", "Num \($0)") } +
            [RemoteKey("numLock", "Num lock"), RemoteKey("numDecimal", "Decimal"), RemoteKey("numDivide", "Divide"),
             RemoteKey("numMultiply", "Multiply"), RemoteKey("numSubtract", "Minus"), RemoteKey("numAdd", "Plus"), RemoteKey("numEnter", "Num enter")]
        case .punctuation: return [RemoteKey("semicolon", ";"), RemoteKey("equals", "="), RemoteKey("comma", ","), RemoteKey("minus", "-"), RemoteKey("period", "."),
                                   RemoteKey("slash", "/"), RemoteKey("grave", "\u{0060}"), RemoteKey("bracketLeft", "["), RemoteKey("backslash", "\\"), RemoteKey("bracketRight", "]"), RemoteKey("quote", "'"), RemoteKey("intlBackslash", "ISO extra")]
        }
    }

    static let legacy = Set(["enter", "escape", "space", "tab", "backspace", "up", "left", "right", "down", "start"])
}

struct KeyStudio: View {
    let extended: Bool
    let connected: Bool
    let sending: Bool
    let feedback: String?
    @Binding var draft: String
    let sendText: () -> Void
    let stroke: (String, [String]) -> Void
    @State private var keysMode = false
    @State private var bank = KeyBank.navigation
    @State private var armed = Set<String>()
    @FocusState private var editing: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    private let modifiers = [RemoteKey("ctrl", "Ctrl"), RemoteKey("alt", "Alt"), RemoteKey("shift", "Shift"), RemoteKey("win", "Win")]
    private var ready: Bool { connected && !sending }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("Input mode", selection: $keysMode) {
                    Text("Write text").tag(false); Text("PC keys").tag(true)
                }.pickerStyle(.segmented)
                if let feedback {
                    Text(feedback).font(.footnote.weight(.medium)).accessibilityLabel("Remote status: \(feedback)")
                }
                if keysMode {
                    if extended {
                        PanelHeading(title: "Build a shortcut", detail: "Select modifiers, then tap a key. They release together after one press.")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 110 : 66), spacing: 6)], spacing: 6) {
                            ForEach(modifiers) { key in
                                Button(key.label) {
                                    if !armed.insert(key.code).inserted { armed.remove(key.code) }
                                }
                                .buttonStyle(KeyCap(selected: armed.contains(key.code)))
                                .accessibilityAddTraits(armed.contains(key.code) ? .isSelected : [])
                            }
                        }.disabled(!ready)
                        HStack {
                            Picker("Key group", selection: $bank) {
                                ForEach(KeyBank.allCases) { group in Text(group.rawValue).tag(group) }
                            }.pickerStyle(.menu).accessibilityIdentifier("key-group")
                            Spacer()
                            Menu("Edit shortcuts") {
                                ForEach([RemoteKey("c", "Copy"), RemoteKey("v", "Paste"), RemoteKey("x", "Cut"), RemoteKey("z", "Undo"), RemoteKey("a", "Select all")]) { shortcut in
                                    Button(shortcut.label) { armed.removeAll(); stroke(shortcut.code, ["ctrl"]) }
                                }
                            }.disabled(!ready)
                        }
                    } else {
                        PanelHeading(title: "PC keys", detail: "These keys work with this Windows agent. Update the agent to unlock shortcuts, function keys and the number pad.")
                    }
                    keyGrid(extended ? bank.keys : KeyBank.navigation.keys.filter { KeyBank.legacy.contains($0.code) })
                    if extended && bank == .punctuation { Text("Key positions follow the PC’s keyboard layout. To send an exact symbol or accent, use Write text.").font(.footnote).foregroundStyle(.secondary) }
                } else {
                    PanelHeading(title: "Write on your PC", detail: "Focus the text field on Windows. Compose here using your usual iPhone keyboard, then send.")
                    TextField("Text to send", text: $draft, axis: .vertical)
                        .focused($editing).lineLimit(2...7).padding(14).background(.background, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel("Text to send")
                    HStack {
                        Text("\(draft.utf16.count) / 4096").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Spacer()
                        Button(sending ? "Sending…" : "Send text", systemImage: "paperplane.fill", action: sendText)
                            .buttonStyle(.borderedProminent).disabled(!ready || draft.isEmpty || draft.utf16.count > 4096)
                    }
                    Divider()
                    Text("Quick keys").font(.headline)
                    keyGrid([RemoteKey("enter","Enter"), RemoteKey("backspace","Backspace"), RemoteKey("tab","Tab"), RemoteKey("space","Space"), RemoteKey("escape","Esc")])
                }
            }.padding(18)
        }
        .background(Desk.paper)
        .navigationTitle("Keyboard")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: keysMode) { _, _ in editing = false; armed.removeAll() }
        .onChange(of: extended) { _, _ in bank = .navigation; armed.removeAll() }
    }

    private func keyGrid(_ keys: [RemoteKey]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 130 : 84), spacing: 7)], spacing: 7) {
            ForEach(keys) { key in
                Button(key.label) {
                    let mods = modifiers.map(\.code).filter(armed.contains)
                    armed.removeAll()
                    stroke(key.code, mods)
                }.buttonStyle(KeyCap(selected: false)).disabled(!ready)
                .accessibilityIdentifier("key-\(key.code)")
            }
        }
    }
}

private struct KeyCap: ButtonStyle {
    let selected: Bool
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 46).multilineTextAlignment(.center)
            .foregroundStyle(selected ? Desk.ink : Color.primary)
            .background(selected ? Desk.signal : Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(selected ? 0.6 : 0.14), lineWidth: selected ? 2 : 1))
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.65 : 1)
    }
}
