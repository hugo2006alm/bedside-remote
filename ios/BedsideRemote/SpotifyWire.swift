import Foundation

struct SpotifyTimeline: Decodable, Equatable {
    let position: Double
    let duration: Double
    let min: Double
    let max: Double

    var valid: Bool {
        [position, duration, min, max].allSatisfy(\.isFinite) &&
            duration > 0 && duration <= 604800 && position >= 0 && position <= duration &&
            min >= 0 && max <= duration && max > min
    }

    func contains(_ value: Double) -> Bool { valid && value.isFinite && value >= min && value <= max }
}

struct SpotifyPlayback: Decodable, Equatable {
    let title: String
    let artist: String
    let paused: Bool
    let capabilities: [String]
    let timeline: SpotifyTimeline?

    var valid: Bool {
        title.utf16.count <= 128 && artist.utf16.count <= 128 &&
            !title.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) &&
            !artist.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) &&
            !capabilities.isEmpty && capabilities.count <= 4 && Set(capabilities).count == capabilities.count &&
            capabilities.allSatisfy { ["playPause", "previous", "next", "seek"].contains($0) } &&
            (timeline == nil || timeline?.valid == true) && (!capabilities.contains("seek") || timeline?.valid == true)
    }

    func admits(_ command: String, _ position: Double?) -> Bool {
        guard valid, capabilities.contains(command) else { return false }
        if command == "seek", let position { return timeline?.contains(position) == true }
        return command != "seek" && position == nil
    }
}

struct SpotifyTarget: Decodable, Equatable {
    let routeId: String
    let playback: SpotifyPlayback

    static func decode(_ data: Data) throws -> SpotifyTarget? {
        struct Envelope: Decodable { let version: Int; let target: SpotifyTarget? }
        guard data.count <= 4096,
              let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(fields.keys) == ["version", "target"] else { throw BrowserTargetError.invalid }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard envelope.version == 1 else { throw BrowserTargetError.invalid }
        if fields["target"] is NSNull { return nil }
        guard let value = envelope.target, let target = fields["target"] as? [String: Any],
              Set(target.keys) == ["routeId", "playback"],
              let player = target["playback"] as? [String: Any],
              Set(player.keys) == ["title", "artist", "paused", "capabilities", "timeline"],
              player["timeline"] is NSNull || (player["timeline"] as? [String: Any]).map({
                  Set($0.keys) == ["position", "duration", "min", "max"]
              }) == true,
              let id = UUID(uuidString: value.routeId), id.uuidString.lowercased() == value.routeId,
              value.routeId != "00000000-0000-0000-0000-000000000000", value.playback.valid
        else { throw BrowserTargetError.invalid }
        return value
    }
}

/// A render/gesture token, including the selected computer and local revision.
/// Do not substitute a later target even if the app and title look the same.
struct SpotifyBinding: Equatable {
    let revision: UUID
    let deviceId: String
    let routeId: String

    func admits(current: SpotifyBinding?, selectedDevice: String?, fresh: Bool, visibleAndConnected: Bool) -> Bool {
        visibleAndConnected && fresh && current == self && deviceId == selectedDevice
    }
}

enum ContextRemoteSurface: Equatable { case universal, browser, spotify }

enum SpotifyFollowPolicy {
    static func surface(current: ContextRemoteSurface, following: Bool, verifiedSpotify: Bool,
                        blocked: Bool, connected: Bool) -> ContextRemoteSurface {
        guard connected else { return .universal }
        guard following, !blocked else { return current }
        return verifiedSpotify ? .spotify : .universal
    }
}
