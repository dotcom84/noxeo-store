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
    private(set) var store: Offer?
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
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled
    var alert: String?
    private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored let client = Client()
    /// Opens the main window; set by whichever view exists first.
    @ObservationIgnored var showWindow: () -> Void = {}
    /// Opened from Downloads or a disk image: background check and self-update cannot work from there.
    let misplaced = SelfUpdate.own(Bundle.main.bundleURL, identifier: Settings.identifier) == nil

    var updates: [Offer] { ([store].compactMap(\.self) + offers).filter(\.hasUpdate) }
    func offer(_ id: String) -> Offer? { store?.id == id ? store : offers.first { $0.id == id } }
    static func isStore(_ offer: Offer) -> Bool { offer.id == Settings.identifier }
    /// The store restarts after its own update, so nothing else may be running then, and nothing may start.
    func isBlocked(_ offer: Offer) -> Bool {
        Self.isStore(offer) ? tasks.keys.contains { $0 != offer.id } : tasks[Settings.identifier] != nil
    }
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
        // Keeps the menu bar current. The background check may have run in the meantime, or the interval has passed.
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(600))
            let last = Settings.store.object(forKey: Settings.lastCheck) as? Date
            let due = Schedule(hours: Settings.store.integer(forKey: Settings.intervalHours)).isDue(last: last)
            guard due || last != lastCheck else { continue }
            await refresh()
            if due { await BackgroundCheck.announce(updates) }
        }
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let result = await Refresh.run(repos, client: client)
        (offers, problems, indexes) = (result.offers, result.problems, result.indexes)
        store = result.store ?? store
        if !result.indexes.isEmpty || result.store != nil {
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
        guard tasks[offer.id] == nil, !isBlocked(offer) else { return }
        failures[offer.id] = nil
        stages[offer.id] = .downloading(0)
        tasks[offer.id] = Task {
            do {
                try await installer(offer).install(offer, replacingSelf: Self.isStore(offer)) { stage in
                    Task { @MainActor in if self.tasks[offer.id] != nil { self.stages[offer.id] = stage } }
                }
                if Self.isStore(offer) { return try restart() }
                Settings.set(offer.repo.key, for: offer.id, in: Settings.origins)
            } catch is CancellationError {
            } catch { failures[offer.id] = error.localizedDescription }
            tasks[offer.id] = nil
            stages[offer.id] = nil
            await refresh()
        }
    }

    /// The store itself comes last, on its own.
    func installAll() {
        let apps = updates.filter { !Self.isStore($0) }
        (apps.isEmpty ? updates : apps).forEach(install)
    }

    private func installer(_ offer: Offer) -> Installer {
        #if DEBUG
        if Self.isStore(offer) { return Installer(client: client, signing: .development) }
        #endif
        return Installer(client: client)
    }

    /// The new bundle is in place; a small helper opens it once this process is gone.
    private func restart() throws {
        let helper = Process()
        helper.executableURL = URL(filePath: "/bin/sh")
        helper.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh",
                            "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
        try helper.run()
        NSApp.terminate(nil)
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

    // MARK: Menu bar and background check

    func setOpensAtLogin(_ on: Bool) async {
        do {
            if on { try SMAppService.mainApp.register() } else { try await SMAppService.mainApp.unregister() }
        } catch { alert = error.localizedDescription }
        opensAtLogin = SMAppService.mainApp.status == .enabled
        if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    /// Both can change in System Settings while the store is open.
    func updatePermissions() async {
        background = BackgroundCheck.service.status
        opensAtLogin = SMAppService.mainApp.status == .enabled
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
