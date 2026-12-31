import Foundation

/// A repo the user trusts. The key is pinned when it is added and never changes silently.
public struct Repo: Codable, Sendable, Identifiable, Equatable {
    public var url: URL
    public var key: String
    public var name: String
    public var enabled = true
    public var id: String { key }

    public init(url: URL, key: String, name: String, enabled: Bool = true) {
        (self.url, self.key, self.name, self.enabled) = (url, key, name, enabled)
    }
}

/// directory/repos.json on GitHub: public repos to choose from. Only a suggestion list: once a repo is added,
/// changes in the directory do not touch its pinned key.
public struct Directory: Codable, Sendable {
    public struct Entry: Codable, Sendable, Identifiable, Equatable {
        public var name: String
        public var description: String
        public var url: URL
        public var key: String
        public var maintainer: String
        public var id: String { key }
    }
    public var format: Int
    public var repos: [Entry]

    public static func decode(_ data: Data) throws -> Directory {
        let directory = try JSONDecoder().decode(Directory.self, from: data)
        guard directory.format == 1 else { throw StoreError.unsupportedFormat(directory.format) }
        return directory
    }
}

/// What the user typed or pasted. Accepts "example.org/apps", a full repo.json address, and an optional
/// "#key=…" part that carries the expected key.
public struct RepoAddress: Sendable, Equatable {
    public var url: URL
    public var key: String?

    public init(_ text: String) throws {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text), let host = parts.host(), !host.isEmpty,
              host == "localhost" || host.contains(".") && !host.hasSuffix(".") else { throw StoreError.badAddress }
        guard parts.user == nil, parts.password == nil else { throw StoreError.badAddress }
        if let fragment = parts.fragment, fragment.hasPrefix("key=") {
            // Accept URL-safe base64 as well.
            var key = String(fragment.dropFirst(4)).replacing("-", with: "+").replacing("_", with: "/")
            key += String(repeating: "=", count: (4 - key.count % 4) % 4)
            guard Data(base64Encoded: key)?.count == 32 else { throw StoreError.badAddress }
            self.key = key
        }
        parts.fragment = nil
        if !parts.path.hasSuffix(".json") { parts.path += parts.path.hasSuffix("/") ? "repo.json" : "/repo.json" }
        guard let url = parts.url else { throw StoreError.badAddress }
        try Client.checkURL(url)
        self.url = url
    }
}

private extension URLComponents {
    func host() -> String? { host }
}

/// Everything the "add repo" sheet shows before the user trusts a repo.
public struct Inspection: Sendable, Equatable {
    public var repo: Repo
    public var index: RepoIndex
    public var fingerprint: String { Envelope.fingerprint(repo.key) }
}

/// The list of trusted repos on disk.
public struct RepoList: Sendable {
    let file: URL
    public init(file: URL) { self.file = file }

    public func load() throws -> [Repo] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([Repo].self, from: Data(contentsOf: file))
    }

    public func save(_ repos: [Repo]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(repos).write(to: file, options: .atomic)
    }
}
