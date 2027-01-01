import StoreCore
import SwiftUI

struct MenuBarLabel: View {
    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow
    let openOnLaunch: Bool

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "arrow.down.app")
            if !model.updates.isEmpty { Text("\(model.updates.count)") }
        }
        .accessibilityLabel(model.updates.isEmpty ? "noxeo Store" : "noxeo Store, offene Updates: \(model.updates.count)")
        .onAppear {
            model.showWindow = { openWindow(id: "store"); NSApp.activate() }
            if openOnLaunch { model.showWindow() }
        }
    }
}

/// The small window below the menu bar icon: state, updates and the installed apps at a glance.
struct MenuBarView: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @AppStorage(Settings.intervalHours) private var hours = 4
    @State private var listHeight: CGFloat = 0

    private var current: [Offer] { model.offers.filter { $0.installed != nil && !pending.contains($0) } }
    /// Updates and everything that is being installed right now.
    private var pending: [Offer] {
        let updates = model.updates
        return updates + model.offers.filter { offer in
            !updates.contains(offer) && (model.stages[offer.id] != nil || model.failures[offer.id] != nil)
        }
    }
    private var waiting: [Offer] { model.updates.filter { model.stages[$0.id] == nil && !model.isBlocked($0) } }
    private var more: Int { model.offers.count { $0.installed == nil && model.stages[$0.id] == nil } }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    notices
                    if !pending.isEmpty { updates }
                    if !current.isEmpty { installed }
                    if more > 0 { discover }
                }
                .padding(.horizontal, 10).padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize).scrollIndicators(.never).frame(height: min(listHeight, 520))
            Divider()
            footer.padding(.horizontal, 12).padding(.vertical, 10)
        }
        .frame(width: 348)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.16))
                if model.refreshing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: symbol).font(.system(size: 19, weight: .semibold)).foregroundStyle(tint)
                }
            }
            .frame(width: 42, height: 42).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.title3.weight(.semibold))
                TimelineView(.periodic(from: .now, by: 30)) { _ in
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button("Jetzt prüfen", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                .labelStyle(.iconOnly).buttonBorderShape(.circle).controlSize(.large)
                .disabled(model.refreshing).help(nextCheck)
        }
    }

    private var calm: Bool { model.updates.isEmpty && model.stages.isEmpty }
    private var troubled: Bool { !model.problems.isEmpty || !model.failures.isEmpty }
    private var tint: Color { !calm ? .accentColor : model.repos.isEmpty || troubled ? .orange : .green }
    private var symbol: String { !calm ? "arrow.down" : model.repos.isEmpty ? "plus" : troubled ? "exclamationmark" : "checkmark" }

    private var title: String {
        switch model.updates.count {
        case 0 where !calm: "Wird installiert"
        case 0 where model.repos.isEmpty: "Noch keine Repos"
        case 0 where !model.failures.isEmpty: "Nicht alles installiert"
        case 0 where !model.problems.isEmpty: "Nicht alles geprüft"
        case 0: "Alles aktuell"
        case 1: "Ein Update"
        default: "\(model.updates.count) Updates"
        }
    }

    private var subtitle: String {
        if model.refreshing { return "Suche nach Updates …" }
        guard let last = model.lastCheck else { return "Noch nicht geprüft" }
        return last.timeIntervalSinceNow > -60 ? "Gerade geprüft" : "Geprüft \(last.formatted(.relative(presentation: .named)))"
    }

    private var nextCheck: String {
        guard let last = model.lastCheck else { return "Jetzt prüfen" }
        let next = max(last.addingTimeInterval(Double(hours) * 3600), .now)
        return "Jetzt prüfen. Nächste Prüfung von selbst: \(next.formatted(.relative(presentation: .named)))"
    }

    // MARK: Content

    @ViewBuilder private var notices: some View {
        if let alert = model.alert {
            notice(alert, action: "Ausblenden") { model.alert = nil }
        }
        if model.misplaced {
            notice("Zieh den Store in „Programme“, damit er sich selbst aktualisieren kann.", action: "Im Finder zeigen") {
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            }
        }
        if !model.problems.isEmpty {
            notice(problemText, action: "Repos ansehen") { open(.repos) }
        } else if model.repos.isEmpty {
            notice("Füge ein Repo hinzu, um Apps zu installieren und aktuell zu halten.", action: "Repo hinzufügen", warning: false) { open(.repos) }
        }
    }

    private var problemText: String {
        let names = model.repos.filter { model.problems[$0.key] != nil }.map(\.name)
        return names.count == 1 ? "„\(names[0])“ ist gerade nicht erreichbar." : "\(names.count) Repos sind gerade nicht erreichbar."
    }

    private func notice(_ text: String, action: String, warning: Bool = true, perform: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : "shippingbox.fill")
                .foregroundStyle(warning ? Color.orange : .accentColor).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                Button(action, action: perform).controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(10).background(.primary.opacity(0.06), in: .rect(cornerRadius: 12))
    }

    private var updates: some View {
        VStack(alignment: .leading, spacing: 6) {
            heading("Updates") {
                if waiting.count > 1 {
                    Button("Alle aktualisieren") { waiting.forEach(model.install) }.buttonStyle(.borderless).font(.callout.weight(.medium))
                        .foregroundStyle(.tint)
                }
            }
            ForEach(pending) { offer in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        MenuAppIcon(offer: offer, size: 38)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(offer.app.name).fontWeight(.semibold).lineLimit(1)
                            Text(versions(offer)).font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        ActionButton(offer: offer, size: .regular)
                    }
                    if model.stages[offer.id] == nil, model.failures[offer.id] == nil, let notes = firstNotes(offer) {
                        Text(notes).font(.callout).foregroundStyle(.secondary).lineLimit(2).help(offer.release?.notes ?? "")
                    }
                    InstallProgress(offer: offer).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10).background(.primary.opacity(0.06), in: .rect(cornerRadius: 12))
            }
        }
    }

    private func versions(_ offer: Offer) -> String {
        guard let new = offer.release?.version, new != offer.installed?.version else { return offer.installed?.version ?? "" }
        return offer.installed.map { "\($0.version) → \(new)" } ?? "Version \(new)"
    }

    /// The notes without list marks, so that they read well in two lines.
    private func firstNotes(_ offer: Offer) -> String? {
        let lines = (offer.release?.notes ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " -*•#\t")) }.filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines.joined(separator: " · ")
    }

    private var installed: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading("Installiert") { EmptyView() }.padding(.bottom, 4)
            ForEach(current) { offer in
                MenuRow(hint: "Öffnen") {
                    dismiss()
                    model.open(offer)
                } content: {
                    MenuAppIcon(offer: offer, size: 28)
                    Text(offer.app.name).lineLimit(1)
                    Spacer(minLength: 4)
                } detail: {
                    Text(offer.installed?.version ?? "")
                }
                .accessibilityLabel("\(offer.app.name) öffnen, Version \(offer.installed?.version ?? "")")
            }
        }
    }

    private var discover: some View {
        MenuRow(hint: nil) { open(.discover) } content: {
            Image(systemName: "square.grid.2x2").foregroundStyle(.secondary).frame(width: 28, height: 28)
            Text(more == 1 ? "Eine weitere App entdecken" : "\(more) weitere Apps entdecken")
            Spacer(minLength: 4)
        } detail: {
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
        }
    }

    private func heading(_ text: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack { Text(text).font(.callout.weight(.semibold)).foregroundStyle(.secondary); Spacer(); trailing() }.padding(.horizontal, 6)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Button { open(model.updates.isEmpty ? nil : .updates) } label: {
                Text("Store öffnen").frame(maxWidth: .infinity)
            }
            Menu {
                Button("Einstellungen …", systemImage: "gearshape") {
                    dismiss()
                    NSApp.activate()
                    openSettings()
                }
                Button("Repos verwalten", systemImage: "shippingbox") { open(.repos) }
                Divider()
                Button("noxeo Store beenden", systemImage: "power") { NSApp.terminate(nil) }
            } label: { Label("Mehr", systemImage: "ellipsis") }
            .labelStyle(.iconOnly).menuIndicator(.hidden).buttonBorderShape(.circle).fixedSize()
        }
        .controlSize(.large)
    }

    private func open(_ page: Model.Page?) {
        if let page { model.page = page }
        dismiss()
        model.showWindow()
    }
}

/// Installed apps show the icon from the Mac: at once and without a network.
private struct MenuAppIcon: View {
    let offer: Offer
    let size: CGFloat
    var body: some View {
        if let url = offer.installed?.url, !Model.isStore(offer) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path(percentEncoded: false))).resizable().scaledToFit()
                .frame(width: size, height: size).accessibilityHidden(true)
        } else { AppIcon(offer: offer, size: size) }
    }
}

/// A row that reacts like a menu entry. While the pointer is over it, the hint replaces the detail.
private struct MenuRow<Content: View, Detail: View>: View {
    let hint: String?
    let action: () -> Void
    @ViewBuilder let content: Content
    @ViewBuilder let detail: Detail
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                content
                Group {
                    if hovered, let hint { Text(hint).fontWeight(.medium).foregroundStyle(.tint) } else { detail.foregroundStyle(.secondary) }
                }
                .font(.callout).monospacedDigit()
            }
            .padding(.horizontal, 6).padding(.vertical, 5).contentShape(.rect)
            .background(.primary.opacity(hovered ? 0.08 : 0), in: .rect(cornerRadius: 9))
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
    }
}
