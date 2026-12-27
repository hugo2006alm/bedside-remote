import Foundation

/// Text never leaves the phone while editing. A stale ACK, even after an A → B → A edit,
/// must not erase the new draft. This value is intentionally never persisted.
struct DeskDraft {
    struct Ticket: Equatable {
        let device: String
        let text: String
        let revision: UInt64
    }

    private(set) var text = ""
    private var device: String?
    private var revision: UInt64 = 0

    mutating func edit(_ value: String, on device: String?) {
        guard let device else { return }
        guard self.device != device || text != value else { return }
        self.device = device
        text = value
        revision &+= 1
    }

    func ticket(for selected: String?) -> Ticket? {
        guard let device, selected == device, !text.isEmpty, text.utf16.count <= 4096 else { return nil }
        return Ticket(device: device, text: text, revision: revision)
    }

    mutating func accept(_ ticket: Ticket, selected: String?) {
        guard self.ticket(for: selected) == ticket else { return }
        clear()
    }

    mutating func clear() {
        revision &+= 1
        text = ""
        device = nil
    }
}
