import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

struct Endpoint: Codable, Equatable {
    let host: String
    let port: UInt16

    init?(_ host: String, _ port: UInt16) {
        guard port != 0 else { return nil }
        var v4 = in_addr()
        var v6 = in6_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            let ip = UInt32(bigEndian: v4.s_addr)
            guard ip >> 24 == 10 || ip >> 24 == 127 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8 else { return nil }
        } else if inet_pton(AF_INET6, host, &v6) == 1 {
            let bytes = withUnsafeBytes(of: v6) { Array($0) }
            guard host == "::1" || bytes[0] & 0xfe == 0xfc || (bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80) else { return nil }
        } else {
            return nil
        }
        self.host = host
        self.port = port
    }

    func url(_ scheme: String, _ path: String) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = host.contains(":") ? "[\(host)]" : host
        parts.port = Int(port)
        parts.path = path
        return parts.url!
    }
}

struct Computer: Codable, Identifiable {
    let id: String
    let name: String
    let endpoint: Endpoint
    let pin: String
    let token: String
}

struct PairResponse: Decodable {
    let version: Int
    let deviceId: String
    let token: String
    let deviceName: String
}

struct Snapshot: Decodable {
    struct Session: Decodable, Identifiable {
        let sessionId: String
        let title: String
        var id: String { sessionId }
    }

    struct Playback: Decodable {
        let platform: String
        let title: String
        let paused: Bool
        let position: Double
        let duration: Double
        let capabilities: [String]
        let error: String?
        var videoId: String? = nil
        var tabId: Int? = nil
        var ended: Bool? = nil
    }

    struct QueueItem: Decodable, Identifiable {
        let entryId: String
        let title: String
        var id: String { entryId }
    }

    let version: Int
    let type: String
    let activeSessionId: String?
    let sessions: [Session]
    let playback: Playback?
    let queue: [QueueItem]
    let currentEntryId: String?
}

enum BrowserMode: Equatable {
    case unknown, legacy, guarded, guardedRelative

    var targetVersion: Int? {
        switch self {
        case .guarded: 1
        case .guardedRelative: 2
        default: nil
        }
    }

    static func negotiate(_ controls: [String]) -> BrowserMode {
        if controls.contains("relativeSeekV1") {
            return controls.contains("guardedBrowserV1") ? .guardedRelative : .unknown
        }
        return controls.contains("guardedBrowserV1") ? .guarded : .legacy
    }
}

// A fixed step is distinct from an absolute seek. Only an old agent (or YouTube)
// uses the previously rendered position; a negotiated Netflix step never does.
struct BrowserStep {
    let command: String
    let position: Double?

    static func isRelative(_ command: String?) -> Bool {
        command == "seekBack10" || command == "seekForward10"
    }

    static func make(forward: Bool, playback: Snapshot.Playback, binding: BrowserBinding) -> BrowserStep? {
        guard playback.capabilities.contains("seek"), playback.duration.isFinite, playback.duration > 0 else { return nil }
        if playback.platform == "netflix", let ready = binding.relativeSeek {
            guard ready, binding.routeId != nil else { return nil }
            return BrowserStep(command: forward ? "seekForward10" : "seekBack10", position: nil)
        }
        let position = forward ? min(playback.duration, playback.position + 10) : max(0, playback.position - 10)
        return BrowserStep(command: "seek", position: position)
    }
}

// A rendered target is a locally revocable ticket, not a lookup at tap time.
struct BrowserBinding: Equatable {
    let revision: UUID
    let sessionId: String
    let routeId: String?
    // nil means v1/legacy; false means v2 explicitly has no current step support.
    let relativeSeek: Bool?

    init(revision: UUID, sessionId: String, routeId: String?, relativeSeek: Bool? = nil) {
        self.revision = revision
        self.sessionId = sessionId
        self.routeId = routeId
        self.relativeSeek = relativeSeek
    }

    func admits(current: BrowserBinding?, selectedSession: String?, guarded: Bool,
                fresh: Bool, visibleAndConnected: Bool) -> Bool {
        visibleAndConnected && current == self && selectedSession == sessionId &&
            (guarded ? routeId != nil && fresh : routeId == nil)
    }
}
struct BrowserTarget: Decodable {
    let sessionId: String
    let routeId: String
    let playback: Snapshot.Playback
    let relativeSeek: Bool?

    func matches(selectedSession: String?, selectedPlayback: Snapshot.Playback?) -> Bool {
        guard let tab = playback.tabId, let selectedPlayback else { return false }
        return selectedSession == sessionId && selectedPlayback.tabId == tab &&
            selectedPlayback.platform == playback.platform
    }

    static func decode(_ data: Data, expectedVersion: Int = 1) throws -> BrowserTarget? {
        struct Envelope: Decodable { let version: Int; let target: BrowserTarget? }
        let allowed: Set<String> = ["platform", "tabId", "videoId", "title", "channel", "paused", "position", "duration", "ended", "capabilities", "error"]
        guard data.count <= 4096,
              let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(fields.keys) == ["version", "target"] else { throw BrowserTargetError.invalid }
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        guard [1, 2].contains(expectedVersion), envelope.version == expectedVersion else { throw BrowserTargetError.invalid }
        if fields["target"] is NSNull { return nil }
        let keys: Set<String> = expectedVersion == 2 ? ["sessionId", "routeId", "playback", "relativeSeek"] : ["sessionId", "routeId", "playback"]
        guard let value = envelope.target, let target = fields["target"] as? [String: Any],
              Set(target.keys) == keys,
              expectedVersion != 2 || value.relativeSeek != nil,
              let player = target["playback"] as? [String: Any],
              Set(player.keys).isSubset(of: allowed),
              Set(["platform", "tabId", "title", "paused", "position", "duration", "ended", "capabilities"]).isSubset(of: Set(player.keys)),
              let tab = value.playback.tabId, tab >= 0, value.playback.ended != nil,
              !value.sessionId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.sessionId.utf8.count <= 128,
              ["videoId", "channel", "error"].allSatisfy({ player[$0] == nil || player[$0] is String }),
              value.playback.videoId.map({ $0.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil }) ?? true,
              Set(value.playback.capabilities).count == value.playback.capabilities.count,
              let uuid = UUID(uuidString: value.routeId), uuid.uuidString.lowercased() == value.routeId,
              value.routeId != "00000000-0000-0000-0000-000000000000",
              ["youtube", "netflix"].contains(value.playback.platform),
              value.playback.position.isFinite, value.playback.position >= 0,
              value.playback.duration.isFinite, value.playback.duration >= 0,
              value.relativeSeek != true || (value.playback.platform == "netflix" && value.playback.capabilities.contains("seek")),
              value.playback.capabilities.allSatisfy({ ["playPause", "seek", "skipIntro", "skipRecap", "nextEpisode", "fullscreen", "subtitles", "audio"].contains($0) })
        else { throw BrowserTargetError.invalid }
        return value
    }
}
enum BrowserTargetError: Error { case invalid }

struct Catalog: Decodable {
    struct App: Decodable, Identifiable, Equatable {
        enum Kind: String, Decodable, Equatable {
            case browser, app

            var displayLabel: String { self == .browser ? "Browser" : "App" }
            var accessibilityLabel: String { self == .browser ? "Browser destination" : "Installed app" }
        }
        let appId: String
        let name: String
        let kind: Kind
        var id: String { appId }
    }
    let version: Int
    let controls: [String]
    let apps: [App]

    static func decode(_ data: Data) throws -> Catalog {
        guard data.count <= 65536,
              let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(fields.keys) == ["version", "controls", "apps"],
              let rawApps = fields["apps"] as? [[String: Any]],
              rawApps.allSatisfy({ app in
                  Set(app.keys) == ["appId", "name", "kind"] &&
                      ["browser", "app"].contains(app["kind"] as? String ?? "")
              }) else { throw BrowserTargetError.invalid }
        let value = try JSONDecoder().decode(Catalog.self, from: data)
        guard value.version == 1, value.controls.count <= 8, value.apps.count <= 5,
              Set(value.controls).count == value.controls.count,
              value.controls.allSatisfy({ $0.range(of: "^[A-Za-z][A-Za-z0-9]{0,63}$", options: .regularExpression) != nil }),
              Set(value.apps.map(\.appId)).count == value.apps.count,
              value.apps.allSatisfy({ ["youtube", "netflix", "spotify", "stremio", "vlc"].contains($0.appId) &&
                  (1...64).contains($0.name.utf16.count) }) else { throw BrowserTargetError.invalid }
        return value
    }
}

// The row is a locally rendered choice, not a playback capability or a new wire target.
struct AppLaunchSelection {
    let deviceID: String?
    let app: Catalog.App

    func admits(selectedDeviceID: String?, connected: Bool, catalog: Catalog?) -> Bool {
        connected && deviceID != nil && selectedDeviceID == deviceID && catalog?.apps.contains(app) == true
    }
}

enum BrowserWireAdmission {
    static func rejectsRawRelativeSeek(_ action: String, command: String?) -> Bool {
        action == "media.command" && ["seekForward", "seekBackward"].contains(command ?? "")
    }

    static func allowsDispatch(_ action: String, pending: Bool) -> Bool {
        pending || !["browser.select", "browser.command", "browser.commandFor", "browser.navigate", "browser.navigateFor"].contains(action)
    }
}

struct Acknowledgement: Decodable {
    let id: String
    let ok: Bool
    let error: String?
}

func youtubeURL(_ raw: String) -> String? {
    guard raw.utf8.count <= 4096,
          let url = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
          url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
          url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return nil }
    let segments = url.path.split(separator: "/", omittingEmptySubsequences: false)
    let id: String?
    if host == "youtu.be" && segments.count == 2 {
        id = String(segments[1])
    } else if ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"].contains(host) {
        if url.path == "/watch" {
            id = url.queryItems?.first(where: { $0.name == "v" })?.value
        } else if segments.count == 3 && ["shorts", "live", "embed"].contains(String(segments[1])) {
            id = String(segments[2])
        } else {
            id = nil
        }
    } else {
        return nil
    }
    guard let id, id.utf8.count == 11, id.range(of: "^[A-Za-z0-9_-]{11}$", options: .regularExpression) != nil else { return nil }
    return "https://www.youtube.com/watch?v=\(id)"
}

// Compare the release workflow's numeric core and SemVer prerelease identifiers.
func versionIsNewer(_ candidate: String, than current: String) -> Bool {
    func parse(_ version: String) -> (core: [Int], prerelease: [Substring])? {
        let raw = version.hasPrefix("v") ? version.dropFirst() : Substring(version)
        let pieces = raw.split(separator: "-", maxSplits: 1)
        guard let first = pieces.first else { return nil }
        let core = first.split(separator: ".", omittingEmptySubsequences: false)
        let values = core.compactMap { Int($0) }
        guard core.count == 3, values.count == 3, values.allSatisfy({ $0 >= 0 }) else { return nil }
        return (values, pieces.count == 2 ? pieces[1].split(separator: ".") : [])
    }
    guard let lhs = parse(candidate), let rhs = parse(current) else { return false }
    if lhs.core != rhs.core { return rhs.core.lexicographicallyPrecedes(lhs.core) }
    if lhs.prerelease.isEmpty || rhs.prerelease.isEmpty {
        return lhs.prerelease.isEmpty && !rhs.prerelease.isEmpty
    }
    for (a, b) in zip(lhs.prerelease, rhs.prerelease) where a != b {
        if let a = Int(a) { return Int(b).map { a > $0 } ?? false }
        if Int(b) != nil { return true }
        return a > b
    }
    return lhs.prerelease.count > rhs.prerelease.count
}
