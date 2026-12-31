import CryptoKit
import Foundation

/// repo.json: the index as text plus its signature in ONE file, so a client never sees a new index with an old
/// signature. Documented in docs/REPO-FORMAT.md.
public struct Envelope: Codable, Sendable {
    public var format: Int
    public var key: String
    public var signature: String
    public var index: String

    static let context = "macos-app-repo/1\n"

    /// Verifies the signature and every entry. `expectedKey` is the key pinned when the repo was added.
    public static func open(_ data: Data, expectedKey: String?) throws -> (index: RepoIndex, key: String) {
        struct Head: Decodable { var format: Int }
        guard let head = try? JSONDecoder().decode(Head.self, from: data) else { throw StoreError.notARepo }
        guard head.format == 1 else { throw StoreError.unsupportedFormat(head.format) }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { throw StoreError.notARepo }
        // A changed key would also fail below; naming it separately tells the user what happened.
        guard expectedKey == nil || expectedKey == envelope.key else { throw StoreError.wrongRepoKey }
        guard let raw = Data(base64Encoded: envelope.key), let signature = Data(base64Encoded: envelope.signature),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              key.isValidSignature(signature, for: Data((context + envelope.index).utf8)) else {
            throw StoreError.badRepoSignature
        }
        let index: RepoIndex
        do { index = try JSONDecoder().decode(RepoIndex.self, from: Data(envelope.index.utf8)) } catch { throw StoreError.badEntry("unlesbar") }
        try index.validate()
        return (index, envelope.key)
    }

    /// Short form for people to compare.
    public static func fingerprint(_ key: String) -> String {
        let hex = SHA256.hash(data: Data(base64Encoded: key) ?? Data()).prefix(10).map { String(format: "%02X", $0) }.joined()
        return stride(from: 0, to: hex.count, by: 4).map { String(hex.dropFirst($0).prefix(4)) }.joined(separator: " ")
    }
}

public struct RepoIndex: Codable, Sendable, Equatable {
    public var name: String
    public var description: String?
    public var website: URL?
    /// Grows with every publication; an older one is refused (rollback protection).
    public var sequence: Int
    public var apps: [RepoApp]

    func validate() throws {
        guard !name.isEmpty, name.count <= 100, sequence > 0 else { throw StoreError.badEntry("Name oder Stand fehlt") }
        guard Set(apps.map { $0.id.lowercased() }).count == apps.count else { throw StoreError.badEntry("doppelte App") }
        for app in apps {
            guard app.id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9.\-]{1,154}/) != nil, !app.name.isEmpty else { throw StoreError.badEntry(app.id) }
            guard app.team.wholeMatch(of: /[A-Z0-9]{10}/) != nil else { throw StoreError.badEntry("\(app.name): Team-ID") }
            for release in app.releases {
                guard Version(release.version) != nil, Version(release.build) != nil, Version(release.minimumSystem) != nil,
                      release.sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil, release.size > 0,
                      release.size <= RepoRelease.maximumSize else {
                    throw StoreError.badEntry("\(app.name) \(release.version)")
                }
            }
        }
    }
}

public struct RepoApp: Codable, Sendable, Equatable, Identifiable {
    /// Bundle identifier.
    public var id: String
    public var name: String
    public var summary: String?
    public var description: String?
    public var category: String?
    /// Relative to repo.json, or absolute.
    public var icon: String?
    public var screenshots: [String]?
    /// Developer team that signs the app.
    public var team: String
    public var releases: [RepoRelease]

    /// Newest release this Mac can run.
    public func release(system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> RepoRelease? {
        newest(releases.filter { (try? $0.checkSystem(system)) != nil })
    }
    public var latest: RepoRelease? { newest(releases) }
    private func newest(_ list: [RepoRelease]) -> RepoRelease? { list.max { Version($0.build)! < Version($1.build)! } }
}

public struct RepoRelease: Codable, Sendable, Equatable {
    public static let maximumSize: Int64 = 4 * 1024 * 1024 * 1024
    public var version: String
    public var build: String
    public var url: String
    public var size: Int64
    public var sha256: String
    public var minimumSystem: String
    public var architectures: [String]
    public var date: String?
    public var notes: String?

    /// The build decides; the visible version must not go backwards either.
    public func isNewer(than installed: Installed) -> Bool {
        guard let new = Version(version), let old = Version(installed.version),
              let newBuild = Version(build), let oldBuild = Version(installed.build) else { return false }
        return newBuild > oldBuild && new >= old
    }

    public func checkSystem(_ system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) throws {
        let current = Version("\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)")!
        guard let needed = Version(minimumSystem), needed <= current else { throw StoreError.needsNewerSystem(minimumSystem) }
        #if !arch(arm64)
        guard architectures.contains("x86_64") else { throw StoreError.needsAppleSilicon }
        #endif
    }
}
