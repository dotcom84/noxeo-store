import Foundation

/// One app as the store shows it: which repo provides it, what is installed, what can be done.
public struct Offer: Sendable, Identifiable, Equatable {
    public var app: RepoApp
    public var repo: Repo
    public var installed: Installed?
    public var release: RepoRelease?
    public var id: String { app.id }

    public init(app: RepoApp, repo: Repo, installed: Installed?) {
        (self.app, self.repo, self.installed, release) = (app, repo, installed, app.release())
    }

    /// Another developer's app with the same identifier is installed: never touch it.
    public var conflict: Bool { installed.map { $0.team != app.team } ?? false }
    public var hasUpdate: Bool {
        guard let release, let installed, !conflict else { return false }
        return release.isNewer(than: installed)
    }

    public func resolve(_ path: String) -> URL? { URL(string: path, relativeTo: repo.url)?.absoluteURL }

    /// Several repos may carry the same app. The repo it was installed from wins, then the user's order;
    /// repos naming another developer than the installed app come last.
    public static func merge(_ indexes: [(repo: Repo, index: RepoIndex)], origins: [String: String],
                             installed: (String) -> Installed?) -> [Offer] {
        var best: [String: Offer] = [:], order: [String] = []
        for (repo, index) in indexes {
            for app in index.apps {
                let offer = Offer(app: app, repo: repo, installed: installed(app.id))
                guard let current = best[app.id] else { best[app.id] = offer; order.append(app.id); continue }
                let rank = { (o: Offer) in (o.conflict ? 0 : 2) + (origins[o.id] == o.repo.key ? 1 : 0) }
                if rank(offer) > rank(current) { best[app.id] = offer }
            }
        }
        return order.compactMap { best[$0] }
    }

    /// Announces every version once.
    public static func unannounced(_ offers: [Offer], announced: [String: String]) -> [Offer] {
        offers.filter { $0.hasUpdate && announced[$0.id] != $0.release?.build }
    }
}

/// The agent's launchd interval is fixed in its plist, so it wakes hourly and this decides whether a check is due.
public struct Schedule: Sendable {
    public static let wake: TimeInterval = 3600
    public var interval: TimeInterval
    public init(hours: Int) { interval = TimeInterval(max(hours, 1)) * 3600 }

    public func isDue(last: Date?, now: Date = .now) -> Bool {
        guard let last, last <= now else { return true }
        // Half a wake period of slack: a 4 h interval must not slip to 5 h over a few seconds.
        return now.timeIntervalSince(last) >= interval - Self.wake / 2
    }
}
