import AppKit
import Observation
import ServiceManagement
import StoreCore
import SwiftUI
import UserNotifications

@Observable @MainActor
final class Model {
    enum Page: Hashable { case discover, updates, installed, repos }

    var page: Page = .discover
    var query = ""
    private(set) var repos: [Repo] = []
    private(set) var offers: [Offer] = []
    private(set) var indexes: [String: RepoIndex] = [:]
    private(set) var problems: [String: any Error] = [:]
    private(set) var stages: [String: Stage] = [:]
    private(set) var failures: [String: String] = [:]
    private(set) var directory: [Directory.Entry] = []
    private(set) var directoryProblem: String?
    private(set) var refreshing = false
    private(set) var lastCheck: Date?
    private(set) var background = BackgroundCheck.service.status
    private(set) var notificationsDenied = false
    var alert: String?
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored let client = Client()

    var updates: [Offer] { offers.filter(\.hasUpdate) }
    var visible: [Offer] {
        query.isEmpty ? offers : offers.filter { "\($0.app.name) \($0.app.summary ?? "")".localizedStandardContains(query) }
    }

    func start() async {
        do { repos = try Settings.repoList.load() } catch { alert = "Die Repo-Liste ist nicht lesbar: \(error.localizedDescription)" }
        lastCheck = Settings.store.object(forKey: Settings.lastCheck) as? Date
        if repos.isEmpty { page = .repos }
        async let list: Void = loadDirectory()
        await refresh()
        await list
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let result = await Refresh.run(repos, client: client)
        (offers, problems, indexes) = (result.offers, result.problems, result.indexes)
        if !result.indexes.isEmpty {
            lastCheck = .now
            Settings.store.set(lastCheck, forKey: Settings.lastCheck)
        }
        NSApp.dockTile.badgeLabel = updates.isEmpty ? nil : "\(updates.count)"
    }

    // MARK: Repos

    func loadDirectory() async {
        // The bundled copy keeps the list usable offline.
        if let file = Bundle.main.url(forResource: "repos", withExtension: "json"), let data = try? Data(contentsOf: file) {
            directory = (try? Directory.decode(data))?.repos ?? []
        }
        guard let url = Settings.directoryURL else { return }
        do {
            directory = try Directory.decode(await client.fetch(url)).repos
            directoryProblem = nil
        } catch { directoryProblem = error.localizedDescription }
    }

    func isAdded(_ entry: Directory.Entry) -> Bool { repos.contains { $0.key == entry.key } }

    func inspect(_ text: String) async throws -> Inspection {
        try await client.inspect(RepoAddress(text), known: repos)
    }

    func add(_ entry: Directory.Entry) async {
        do {
            var address = try RepoAddress(entry.url.absoluteString)
            address.key = entry.key
            add(try await client.inspect(address, known: repos))
        } catch { alert = "„\(entry.name)“ lässt sich nicht hinzufügen. \(error.localizedDescription)" }
    }

    func add(_ inspection: Inspection) {
        guard !repos.contains(where: { $0.key == inspection.repo.key }) else { return }
        change { $0.append(inspection.repo) }
    }

    func remove(_ repo: Repo) { change { $0.removeAll { $0.key == repo.key } } }
    func setEnabled(_ enabled: Bool, _ repo: Repo) {
        change { list in if let i = list.firstIndex(where: { $0.key == repo.key }) { list[i].enabled = enabled } }
    }
    func move(from: IndexSet, to: Int) { change { $0.move(fromOffsets: from, toOffset: to) } }

    private func change(_ edit: (inout [Repo]) -> Void) {
        var next = repos
        edit(&next)
        do { try Settings.repoList.save(next) } catch { alert = error.localizedDescription; return }
        repos = next
        Task { await refresh() }
    }

    // MARK: Apps

    func install(_ offer: Offer) {
        guard tasks[offer.id] == nil else { return }
        failures[offer.id] = nil
        stages[offer.id] = .downloading(0)
        tasks[offer.id] = Task {
            do {
                try await Installer(client: client).install(offer) { stage in
                    Task { @MainActor in if self.tasks[offer.id] != nil { self.stages[offer.id] = stage } }
                }
                Settings.set(offer.repo.key, for: offer.id, in: Settings.origins)
            } catch is CancellationError {
            } catch { failures[offer.id] = error.localizedDescription }
            tasks[offer.id] = nil
            stages[offer.id] = nil
            await refresh()
        }
    }

    func cancel(_ offer: Offer) { tasks[offer.id]?.cancel() }

    func open(_ offer: Offer) {
        guard let url = offer.installed?.url else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            if let error { Task { @MainActor in self.alert = error.localizedDescription } }
        }
    }

    /// Asks politely; the app may still want to save something.
    func quit(_ offer: Offer) {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: offer.id) { app.terminate() }
    }

    func uninstall(_ offer: Offer) {
        guard let url = offer.installed?.url else { return }
        guard !Installed.isRunning(offer.id) else { alert = "Beende \(offer.app.name) zuerst."; return }
        NSWorkspace.shared.recycle([url]) { _, error in
            Task { @MainActor in
                if let error { self.alert = error.localizedDescription } else { Settings.set(nil, for: offer.id, in: Settings.origins) }
                await self.refresh()
            }
        }
    }

    // MARK: Background check

    /// Both can change in System Settings while the store is open.
    func updatePermissions() async {
        background = BackgroundCheck.service.status
        notificationsDenied = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    func setBackground(_ on: Bool) async {
        do {
            if on {
                try BackgroundCheck.service.register()
            } else { try await BackgroundCheck.service.unregister() }
        } catch {
            if BackgroundCheck.service.status != .requiresApproval { alert = error.localizedDescription }
        }
        background = BackgroundCheck.service.status
        if on, background == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        // Last, because it returns only once the user has answered; checking must not depend on that.
        if on { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        await updatePermissions()
    }
}
