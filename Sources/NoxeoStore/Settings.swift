import Foundation
import StoreCore

/// Shared between the app and the background check.
enum Settings {
    // UserDefaults is documented as thread-safe.
    nonisolated(unsafe) static let store = UserDefaults.standard
    static let intervalHours = "intervalHours", notify = "notify", lastCheck = "lastCheck"
    static let origins = "origins", announced = "announced", available = "available"

    static func register() { store.register(defaults: [intervalHours: 4, notify: true]) }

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
        let support = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "noxeo-store")
        return RepoList(file: support.appending(path: "repos.json"))
    }

    static var directoryURL: URL? {
        (Bundle.main.object(forInfoDictionaryKey: "StoreDirectoryURL") as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }
}

/// Reads all enabled repos. One broken repo never hides the others.
struct Refresh: Sendable {
    var offers: [Offer] = []
    var problems: [String: any Error] = [:]
    var indexes: [String: RepoIndex] = [:]

    static func run(_ repos: [Repo], client: Client = Client()) async -> Refresh {
        let enabled = repos.filter(\.enabled)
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
        return refresh
    }
}
