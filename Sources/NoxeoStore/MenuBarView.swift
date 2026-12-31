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

struct MenuBarView: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                if let last = model.lastCheck {
                    Text("Geprüft \(last, format: .relative(presentation: .named))").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !model.updates.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) { ForEach(model.updates) { row($0) } }
                }
                .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 360).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button("Store öffnen") { open() }
                Spacer()
                Button(model.refreshing ? "Prüfe …" : "Jetzt prüfen") { Task { await model.refresh() } }.disabled(model.refreshing)
                Spacer()
                Button("Beenden") { NSApp.terminate(nil) }
            }
            .buttonStyle(.link)
        }
        .padding(16).frame(width: 380)
    }

    private var title: String {
        switch model.updates.count {
        case 0: "Alles aktuell"
        case 1: "Ein Update"
        default: "\(model.updates.count) Updates"
        }
    }

    private func row(_ offer: Offer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                AppIcon(offer: offer, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.app.name).fontWeight(.semibold)
                    if let old = offer.installed, let new = offer.release {
                        Text("\(old.version) → \(new.version)").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                ActionButton(offer: offer).controlSize(.regular)
            }
            InstallProgress(offer: offer)
        }
    }

    private func open() {
        if !model.updates.isEmpty { model.page = .updates }
        dismiss()
        model.showWindow()
    }
}
