import Foundation
import StoreCore

/// Shared between the app and the background check.
enum Settings {
    // UserDefaults is documented as thread-safe.
    nonisolated(unsafe) static let store = UserDefaults.standard
    static let menuBar = "menuBar", intervalHours = "intervalHours", notify = "notify", lastCheck = "lastCheck"
    static let origins = "origins", announced = "announced", available = "available"

    static func register() { store.register(defaults: [intervalHours: 4, notify: true, menuBar: true]) }

    static func map(_ key: String) -> [String: String] { store.dictionary(forKey: key) as? [String: String] ?? [:] }
    static func set(_ value: String?, for id: String, in key: String) {
        var values = map(key)
        values[id] = value
        store.set(values, forKey: key)
    }

    static func sequence(_ repo: Repo) -> Int { store.integer(forKey: "sequence." + repo.key) }
    static func raise(_ sequence: Int, for repo: Repo) {
        if sequence > self.sequence(repo) { store.set(sequence, forKey: "sequence." + repo.key) }
    }

    static var repoList: RepoList {
        let support = URL.applicationSupportDirectory.appending(path: identifier)
        return RepoList(file: support.appending(path: "repos.json"))
    }

    static let identifier = Bundle.main.bundleIdentifier ?? "noxeo-store"
    static var directoryURL: URL? { address("StoreDirectoryURL") }
    static var updateURL: URL? { address("StoreUpdateURL") }
    private static func address(_ key: String) -> URL? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }
}

/// Reads all enabled repos. One broken repo never hides the others.
struct Refresh: Sendable {
    var offers: [Offer] = []
    /// The store itself, from its GitHub releases.
    var store: Offer?
    var updates: [Offer] { ([store].compactMap(\.self) + offers).filter(\.hasUpdate) }
    var problems: [String: any Error] = [:]
    var indexes: [String: RepoIndex] = [:]

    static func run(_ repos: [Repo], client: Client = Client()) async -> Refresh {
        let enabled = repos.filter(\.enabled)
        async let store = ownUpdate(client)
        var results: [String: Result<RepoIndex, any Error>] = [:]
        await withTaskGroup(of: (String, Result<RepoIndex, any Error>).self) { group in
            for repo in enabled {
                group.addTask {
                    do { return (repo.key, .success(try await client.index(of: repo, minimumSequence: Settings.sequence(repo)))) }
                    catch { return (repo.key, .failure(error)) }
                }
            }
            for await (key, result) in group { results[key] = result }
        }
        var refresh = Refresh(), found: [(repo: Repo, index: RepoIndex)] = []
        for repo in enabled {
            switch results[repo.key] {
            case .success(let index):
                Settings.raise(index.sequence, for: repo)
                refresh.indexes[repo.key] = index
                found.append((repo, index))
            case .failure(let error): refresh.problems[repo.key] = error
            case nil: break
            }
        }
        refresh.offers = Offer.merge(found, origins: Settings.map(Settings.origins)) { Installed.find($0, in: Installed.folders) }
            .filter { $0.id != Settings.identifier }  // never replace the store through a repo
        refresh.store = await store
        return refresh
    }

    private static func ownUpdate(_ client: Client) async -> Offer? {
        guard let url = Settings.updateURL,
              let own = SelfUpdate.own(Bundle.main.bundleURL, identifier: Settings.identifier) else { return nil }
        do {
            return try SelfUpdate.offer(await client.fetch(url), from: url, own: own, identifier: Settings.identifier)
        } catch {
            NSLog("Eigenes Update nicht abrufbar: %@", error.localizedDescription)
            return nil
        }
    }
}
