import StoreCore
import SwiftUI
import UserNotifications

struct StoreApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    init() { Settings.register() }

    var body: some Scene {
        Window("noxeo Store", id: "store") {
            RootView().environment(delegate.model).frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 1080, height: 740)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Nach Updates suchen") { Task { await delegate.model.refresh() } }.keyboardShortcut("r")
            }
        }
        SwiftUI.Settings { SettingsView().environment(delegate.model) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    let model = Model()

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Task { await model.start() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        model.page = .updates
    }
}

struct RootView: View {
    @Environment(Model.self) private var model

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
        .searchable(text: $model.query, placement: .sidebar, prompt: "Apps suchen")
        .onChange(of: model.query) { if !model.query.isEmpty { model.page = .discover } }
        .alert("Das hat nicht geklappt", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
        } message: { Text(model.alert ?? "") }
    }

    private var discoverEmpty: String {
        if !model.query.isEmpty { return "Keine App passt zu deiner Suche." }
        return model.repos.isEmpty ? "Füge zuerst unter „Repos“ ein Repo hinzu." : "Deine Repos enthalten noch keine Apps."
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 4) {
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

    var body: some View {
        Form {
            Toggle(isOn: Binding(get: { model.background == .enabled }, set: { on in Task { await model.setBackground(on) } })) {
                Text("Im Hintergrund nach Updates suchen")
                Text(model.background == .requiresApproval ? "Wartet auf deine Freigabe unter Systemeinstellungen › Anmeldeobjekte."
                     : "Auch wenn der Store nicht geöffnet ist.")
            }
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
