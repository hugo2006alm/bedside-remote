import Foundation

// A presentation hint only, deliberately not a command, capability, or browser-session ID.
enum DeskFocus: String, Decodable { case spotify }

enum FocusRead: Equatable {
    case sample(DeskFocus?)
    case retry
    case unsupported
    case denied

    static func decode(_ data: Data, status: Int) -> FocusRead {
        if status == 404 { return .unsupported }
        if [401, 403].contains(status) { return .denied }
        guard status == 200, data.count <= 4096,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == ["version", "foregroundAppId"] else { return .retry }
        struct Envelope: Decodable { let version: Int; let foregroundAppId: DeskFocus? }
        guard let value = try? JSONDecoder().decode(Envelope.self, from: data), value.version == 1 else { return .retry }
        return .sample(value.foregroundAppId)
    }

    @MainActor static func poll(read: () async throws -> FocusRead,
                                valid: () -> Bool, publish: (DeskFocus?) -> Void,
                                sleep: (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) async {
        var backoff = 2
        while !Task.isCancelled, valid() {
            let result: FocusRead
            do { result = try await read() }
            catch { result = .retry }
            // Never commit a response from an old PC, dead socket, or hidden screen.
            guard !Task.isCancelled, valid() else { return }
            let delay: Int
            switch result {
            case let .sample(app): publish(app); backoff = 2; delay = 1
            case .retry: publish(nil); delay = backoff; backoff = min(8, backoff * 2)
            case .unsupported, .denied: publish(nil); return
            }
            do { try await sleep(delay) } catch { return }
        }
    }
}
