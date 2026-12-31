import Foundation

/// The store's own update: `update.json` of the newest GitHub release, one RepoApp entry. The file needs no signature of
/// its own, because it can only ever offer a newer build with the identifier and the team of the running copy, and the
/// installer then checks Developer ID and notarization of the download.
public enum SelfUpdate {
    public static func offer(_ data: Data, from source: URL, own: Installed, identifier: String) throws -> Offer {
        guard let app = try? JSONDecoder().decode(RepoApp.self, from: data) else { throw StoreError.badEntry("update.json") }
        try RepoIndex(name: app.name, sequence: 1, apps: [app]).validate()
        guard app.id == identifier else { throw StoreError.wrongApp(app.id) }
        guard app.team == own.team else { throw StoreError.otherDeveloper }
        return Offer(app: app, repo: Repo(url: source, key: "", name: "GitHub"), installed: own)
    }

    /// The running copy, if it can replace itself. Opened from Downloads or a disk image, macOS runs it from a
    /// read-only place; nil then.
    public static func own(_ bundle: URL, identifier: String, folders: [URL] = Installed.folders) -> Installed? {
        let parent = bundle.deletingLastPathComponent().standardizedFileURL.path
        guard folders.contains(where: { $0.standardizedFileURL.path == parent }) else { return nil }
        return Installed(bundle: bundle, identifier: identifier)
    }
}
