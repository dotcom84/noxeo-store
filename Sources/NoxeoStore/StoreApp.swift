import StoreCore
import SwiftUI
import UserNotifications

struct StoreApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage(Settings.menuBar) private var menuBar = true
    /// With the menu bar icon its label opens the window, except after login.
    private let opensQuietly: Bool

    init() {
        Settings.register()
        opensQuietly = Settings.store.bool(forKey: Settings.menuBar)
    }

    var body: some Scene {
        Window("noxeo Store", id: "store") {
            RootView().environment(delegate.model).frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 1080, height: 740)
        .defaultLaunchBehavior(opensQuietly ? .suppressed : .automatic)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Nach Updates suchen") { Task { await delegate.model.refresh() } }.keyboardShortcut("r")
            }
        }
        SwiftUI.Settings { SettingsView().environment(delegate.model) }
        MenuBarExtra(isInserted: $menuBar) {
            MenuBarView().environment(delegate.model)
        } label: {
            MenuBarLabel(openOnLaunch: opensQuietly && !delegate.launchedAtLogin).environment(delegate.model)
        }
        .menuBarExtraStyle(.window)
        .onChange(of: menuBar) { delegate.menuBarChanged(menuBar) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    let model = Model()
    private(set) var launchedAtLogin = false
    private var hasMenuBar: Bool { Settings.store.bool(forKey: Settings.menuBar) }
    static var storeWindow: NSWindow? { NSApp.windows.first(where: Self.isStore) }
    private static func isStore(_ window: NSWindow) -> Bool { window.identifier?.rawValue.hasPrefix("store") == true }

    func applicationWillFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if launchedAtLogin, hasMenuBar { NSApp.setActivationPolicy(.accessory) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        // Dock icon only while the window is open.
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(windowOpened), name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(windowClosed), name: NSWindow.willCloseNotification, object: nil)
        Task { await model.start() }
    }

    @objc private func windowOpened(_ notification: Notification) {
        if let window = notification.object as? NSWindow, Self.isStore(window) { NSApp.setActivationPolicy(.regular) }
    }
    @objc private func windowClosed(_ notification: Notification) {
        if let window = notification.object as? NSWindow, Self.isStore(window), hasMenuBar { NSApp.setActivationPolicy(.accessory) }
    }

    /// Without icon and window nothing would be left to reach the app.
    func menuBarChanged(_ on: Bool) {
        guard !on else { return }
        if model.opensAtLogin { Task { await model.setOpensAtLogin(false) } }
        if Self.storeWindow?.isVisible != true { model.showWindow() }
    }

    /// "Later" for the store's own update means: when the user quits it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.storeUpdateIsReady else { return .terminateNow }
        model.replaceStoreBeforeQuit()
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !hasMenuBar }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if Self.storeWindow?.isVisible != true { model.showWindow() }
        return false
    }

    /// Checks made by the running store are announced as well.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        if content.categoryIdentifier == BackgroundCheck.restartCategory, let id = content.userInfo["id"] as? String,
           let offer = model.offer(id) {
            if response.actionIdentifier == BackgroundCheck.restartAction { return model.restart(offer) }
            if response.actionIdentifier == BackgroundCheck.laterAction { return model.postpone(offer) }
        }
        model.page = .updates
        model.showWindow()
    }
}

struct RootView: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: Binding(get: { model.page }, set: { if let page = $0 { model.page = page } })) {
                Label("Entdecken", systemImage: "square.grid.2x2").tag(Model.Page.discover)
                Label("Updates", systemImage: "arrow.down.circle").badge(model.updates.count).tag(Model.Page.updates)
                Label("Installiert", systemImage: "checkmark.circle").tag(Model.Page.installed)
                Label("Repos", systemImage: "shippingbox").badge(model.problems.isEmpty ? nil : Text("!")).tag(Model.Page.repos)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            .safeAreaInset(edge: .bottom) { status }
        } detail: {
            NavigationStack {
                Group {
                    switch model.page {
                    case .discover: AppList(title: "Entdecken", offers: model.visible, empty: discoverEmpty)
                    case .updates: AppList(title: "Updates", offers: model.updates, empty: "Alles aktuell.", notes: true)
                    case .installed: AppList(title: "Installiert", offers: model.offers.filter { $0.installed != nil },
                                             empty: "Von deinen Repos ist noch keine App installiert.", removable: true)
                    case .repos: ReposView()
                    }
                }
                .navigationDestination(for: String.self) { DetailView(id: $0) }
            }
            .id(model.page)
        }
        .onAppear { model.showWindow = { openWindow(id: "store"); NSApp.activate() } }
        .searchable(text: $model.query, placement: .sidebar, prompt: "Apps suchen")
        .onChange(of: model.query) { if !model.query.isEmpty { model.page = .discover } }
        .alert(restartTitle, isPresented: .constant(model.restartOffer != nil), presenting: model.restartOffer) { offer in
            Button("Neu starten") { model.restart(offer) }.disabled(!model.canRestart(offer))
            Button("Später", role: .cancel) { model.postpone(offer) }
        } message: { offer in
            Text("Das Update auf \(offer.release?.version ?? "die neue Version") ist geladen und geprüft. Wenn du ablehnst, wird es installiert, sobald du \(offer.app.name) selbst beendest.")
        }
        .alert("Das hat nicht geklappt", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
        } message: { Text(model.alert ?? "") }
    }

    private var restartTitle: String { model.restartOffer.map { "\($0.app.name) jetzt neu starten?" } ?? "" }

    private var discoverEmpty: String {
        if !model.query.isEmpty { return "Keine App passt zu deiner Suche." }
        return model.repos.isEmpty ? "Füge zuerst unter „Repos“ ein Repo hinzu." : "Deine Repos enthalten noch keine Apps."
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.misplaced {
                Label("Zieh den Store in „Programme“, damit er sich aktualisieren und im Hintergrund prüfen kann.",
                      systemImage: "exclamationmark.triangle").padding(.bottom, 6)
            }
            Text(model.background == .enabled ? "Prüft im Hintergrund" : "Hintergrundprüfung aus").fontWeight(.semibold)
            if let last = model.lastCheck {
                Text("Zuletzt geprüft: \(last, format: .relative(presentation: .named))").foregroundStyle(.secondary)
            }
            Button(model.refreshing ? "Prüfe …" : "Jetzt prüfen") { Task { await model.refresh() } }
                .buttonStyle(.link).disabled(model.refreshing)
        }
        .font(.caption).frame(maxWidth: .infinity, alignment: .leading).padding(14)
    }
}

struct SettingsView: View {
    @Environment(Model.self) private var model
    @Environment(\.openURL) private var openURL
    @AppStorage(Settings.intervalHours) private var hours = 4
    @AppStorage(Settings.notify) private var notify = true
    @AppStorage(Settings.menuBar) private var menuBar = true

    var body: some View {
        Form {
            Toggle(isOn: Binding(get: { model.background == .enabled }, set: { on in Task { await model.setBackground(on) } })) {
                Text("Im Hintergrund nach Updates suchen")
                Text(model.background == .requiresApproval ? "Wartet auf deine Freigabe unter Systemeinstellungen › Anmeldeobjekte."
                     : "Auch wenn der Store nicht geöffnet ist.")
            }
            Toggle(isOn: $menuBar) {
                Text("In der Menüleiste anzeigen")
                Text("Der Store läuft dort weiter, wenn du das Fenster schließt.")
            }
            Toggle("Beim Anmelden in der Menüleiste starten",
                   isOn: Binding(get: { model.opensAtLogin }, set: { on in Task { await model.setOpensAtLogin(on) } }))
                .disabled(!menuBar || model.misplaced)
            Picker("Prüfen alle", selection: $hours) {
                Text("1 Stunde").tag(1); Text("4 Stunden").tag(4); Text("24 Stunden").tag(24)
            }
            Toggle("Mitteilung bei neuen Updates", isOn: $notify)
            if notify, model.notificationsDenied {
                LabeledContent("macOS blockiert Mitteilungen des Stores.") {
                    Button("Erlauben …") { openURL(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) }
                }
            }
        }
        .formStyle(.grouped).frame(width: 480).fixedSize(horizontal: false, vertical: true)
        .task { await model.updatePermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.updatePermissions() }
        }
    }
}
