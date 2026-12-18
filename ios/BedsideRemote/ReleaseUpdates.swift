import Foundation
import Observation

@MainActor
@Observable
final class ReleaseUpdates {
    static let sourceURL = URL(string: "https://raw.githubusercontent.com/hugo2006alm/bedside-remote/sidestore/sidestore-source.json")!
    static let instructionsURL = URL(string: "https://github.com/hugo2006alm/bedside-remote/blob/main/ios/README.md")!
    static var sideStoreURL: URL {
        var url = URLComponents()
        url.scheme = "sidestore"
        url.host = "source"
        url.queryItems = [URLQueryItem(name: "url", value: sourceURL.absoluteString)]
        return url.url!
    }

    struct Update: Equatable {
        let version: String
        let build: Int
    }

    private struct Source: Decodable {
        struct App: Decodable {
            struct Entry: Decodable {
                let version: String
                let buildVersion: String
                let downloadURL: String
                let size: Int
                let sha256: String
            }
            let bundleIdentifier: String
            let versions: [Entry]
        }
        let apps: [App]
    }

    enum Result {
        case current, available(Update)
    }

    private(set) var checking = false
    private(set) var available: Update?
    private(set) var status: String?
    private var lastAttempt: Date?
    static var installedVersion: String { Bundle.main.object(forInfoDictionaryKey: "BedsideVersion") as? String ?? "" }
    static var installedBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }

    func check(explicit: Bool = false) async {
        guard !checking else { return }
        if !explicit, let lastAttempt, Date().timeIntervalSince(lastAttempt) < 6 * 60 * 60 { return }
        checking = true
        lastAttempt = .now
        defer { checking = false }
        do {
            let config = URLSessionConfiguration.ephemeral
            config.httpShouldSetCookies = false
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 10
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }
            let request = URLRequest(url: Self.sourceURL, cachePolicy: .reloadIgnoringLocalCacheData)
            let (body, response) = try await session.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == Self.sourceURL else { throw RemoteError.invalidResponse }
            var data = Data()
            for try await byte in body {
                guard data.count < 64 * 1024 else { throw RemoteError.invalidResponse }
                data.append(byte)
            }
            switch try Self.interpret(data, installedVersion: Self.installedVersion, installedBuild: Self.installedBuild) {
            case .available(let update): available = update; status = nil
            case .current: available = nil; status = explicit ? "This iPhone has the latest SideStore version." : nil
            }
        } catch {
            if Task.isCancelled {
                lastAttempt = nil
            } else if explicit {
                status = "Could not check the official SideStore source. Try again later."
            }
        }
    }

    nonisolated static func interpret(_ data: Data, installedVersion: String, installedBuild: Int) throws -> Result {
        let feed = try JSONDecoder().decode(Source.self, from: data)
        let matching = feed.apps.filter { $0.bundleIdentifier == "com.bedside.remote" }
        guard matching.count == 1, (1...32).contains(matching[0].versions.count), installedBuild > 0 else { throw RemoteError.invalidResponse }
        let corePattern = "(0|[1-9][0-9]{0,8})"
        let tagPattern = "^v\(corePattern)\\.\(corePattern)\\.\(corePattern)-(alpha|beta)\\.[1-9][0-9]{0,8}$"
        let releaseBase = "https://github.com/hugo2006alm/bedside-remote/releases/download/"
        let entries = try matching[0].versions.map { entry -> Update in
            let suffix = entry.downloadURL.split(separator: "/", omittingEmptySubsequences: true)
            guard suffix.count == 8 else { throw RemoteError.invalidResponse }
            let tag = String(suffix[6])
            guard tag.range(of: tagPattern, options: .regularExpression) != nil,
                  tag.split(separator: "-").first == Substring("v" + entry.version),
                  entry.downloadURL == releaseBase + tag + "/bedside-remote-ios-" + tag + "-arm64-sideload.ipa",
                  entry.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
                  (1...128 * 1024 * 1024).contains(entry.size),
                  let build = Int(entry.buildVersion), build > 0, String(build) == entry.buildVersion else { throw RemoteError.invalidResponse }
            return Update(version: tag, build: build)
        }
        guard Set(entries.map(\.build)).count == entries.count,
              Set(entries.map(\.version)).count == entries.count else { throw RemoteError.invalidResponse }
        let update = entries.filter { $0.build > installedBuild && versionIsNewer($0.version, than: installedVersion) }
            .max(by: { versionIsNewer($1.version, than: $0.version) })
        if let update { return .available(update) }
        return .current
    }
}
