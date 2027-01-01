import StoreCore
import SwiftUI

struct AppIcon: View {
    let offer: Offer
    var size: CGFloat = 56
    var body: some View {
        Group {
            if Model.isStore(offer) {
                Image(nsImage: NSApp.applicationIconImage).resizable().scaledToFit()
            } else {
                AsyncImage(url: offer.app.icon.flatMap(offer.resolve)) { $0.resizable().scaledToFit() } placeholder: {
                    Image(systemName: "app.dashed").resizable().scaledToFit().foregroundStyle(.tertiary)
                }
            }
        }
        .frame(width: size, height: size).clipShape(.rect(cornerRadius: size * 0.23)).accessibilityHidden(true)
    }
}

struct AppList: View {
    @Environment(Model.self) private var model
    let title: String
    let offers: [Offer]
    let empty: String
    var notes = false
    var removable = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(offers) { offer in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 14) {
                            NavigationLink(value: offer.id) {
                                HStack(spacing: 14) {
                                    AppIcon(offer: offer)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(offer.app.name).font(.headline)
                                        Text(subtitle(offer)).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                    Spacer(minLength: 0)
                                }.contentShape(.rect)
                            }.buttonStyle(.plain)
                            if removable { Button("Entfernen") { model.uninstall(offer) } }
                            ActionButton(offer: offer)
                        }
                        InstallProgress(offer: offer)
                        if notes, let text = offer.release?.notes { Text(text).textSelection(.enabled).frame(maxWidth: 640, alignment: .leading) }
                    }
                    .padding(.vertical, 12)
                    Divider()
                }
            }
            .padding(24)
        }
        .overlay {
            if offers.isEmpty {
                if model.refreshing { ProgressView() } else { Text(empty).font(.title3).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(title)
        .toolbar {
            if notes, offers.count > 1 { Button("Alle aktualisieren") { offers.forEach(model.install) } }
        }
    }

    private func subtitle(_ offer: Offer) -> String {
        if offer.hasUpdate, let old = offer.installed, let new = offer.release { return "\(old.version) → \(new.version)" }
        if removable, let old = offer.installed { return "Version \(old.version)" }
        return offer.app.summary ?? offer.repo.name
    }
}

struct ActionButton: View {
    @Environment(Model.self) private var model
    let offer: Offer
    var size: ControlSize = .large

    var body: some View {
        Group {
            if model.stages[offer.id] == .waitingForQuit {
                Button("Neu starten") { model.restart(offer) }.buttonStyle(.borderedProminent).disabled(!model.canRestart(offer))
                    .help(model.canRestart(offer) ? "" : "Erst müssen die laufenden Downloads fertig sein.")
            } else if model.stages[offer.id] == .replacing || model.stages[offer.id] == .verifying {
                ProgressView().controlSize(.small)
            } else if model.stages[offer.id] != nil {
                Button("Abbrechen") { model.cancel(offer) }
            } else if offer.hasUpdate {
                Button("Aktualisieren") { model.install(offer) }.buttonStyle(.borderedProminent).disabled(model.isBlocked(offer))
            } else if Model.isStore(offer) {
                Text("Aktuell").foregroundStyle(.secondary)
            } else if offer.installed != nil {
                Button("Öffnen") { model.open(offer) }
            } else {
                Button("Installieren") { model.install(offer) }.buttonStyle(.borderedProminent).disabled(offer.release == nil || model.isBlocked(offer))
            }
        }
        .buttonBorderShape(.capsule).controlSize(size)
    }
}

struct InstallProgress: View {
    @Environment(Model.self) private var model
    let offer: Offer

    var body: some View {
        if let stage = model.stages[offer.id] {
            VStack(alignment: .leading, spacing: 4) {
                if case .downloading(let part) = stage { ProgressView(value: min(part, 1)) }
                Text(label(stage)).font(.callout).foregroundStyle(.secondary)
            }
        } else if let failure = model.failures[offer.id] {
            Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
        } else if offer.conflict {
            Label(StoreError.otherDeveloper.localizedDescription, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
        }
    }

    private func label(_ stage: Stage) -> String {
        switch stage {
        case .downloading(let part):
            "Lädt … \(Int(min(part, 1) * 100)) %" + (offer.release.map { " von \($0.size.formatted(.byteCount(style: .file)))" } ?? "")
        case .verifying: "Prüft Signatur und Notarisierung …"
        case .waitingForQuit: "Bereit. Wird installiert, sobald du \(offer.app.name) neu startest oder beendest."
        case .replacing: "Installiert …"
        }
    }
}

struct DetailView: View {
    @Environment(Model.self) private var model
    let id: String

    var body: some View {
        if let offer = model.offer(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 24) {
                        AppIcon(offer: offer, size: 128)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(offer.app.name).font(.system(size: 34, weight: .bold))
                            if let text = offer.app.summary { Text(text).font(.title3).foregroundStyle(.secondary) }
                            ActionButton(offer: offer)
                        }
                    }
                    InstallProgress(offer: offer)
                    if let shots = offer.app.screenshots, !shots.isEmpty {
                        ScrollView(.horizontal) {
                            HStack(spacing: 14) {
                                ForEach(shots, id: \.self) { shot in
                                    AsyncImage(url: offer.resolve(shot)) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                                        .frame(height: 300).clipShape(.rect(cornerRadius: 12))
                                }
                            }
                        }
                    }
                    if let text = offer.app.description { Text(text).textSelection(.enabled) }
                    if let release = offer.release ?? offer.app.latest {
                        if let notes = release.notes { section("Neu in \(release.version)") { Text(notes).textSelection(.enabled) } }
                        section("Details") {
                            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
                                row("Version", "\(release.version) (\(release.build))")
                                if let installed = offer.installed { row("Installiert", installed.version) }
                                row("Größe", release.size.formatted(.byteCount(style: .file)))
                                row("Benötigt", "macOS \(release.minimumSystem)")
                                row("Läuft auf", release.architectures == ["arm64"] ? "Apple Chip" : "Apple Chip und Intel")
                                row("Repo", offer.repo.name)
                                row("Team-ID", offer.app.team)
                            }
                        }
                    }
                }
                .frame(maxWidth: 760, alignment: .leading).padding(28).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(offer.app.name)
        } else { Text("Diese App ist nicht mehr verfügbar.").foregroundStyle(.secondary) }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { Text(title).font(.title2.bold()); content() }
    }
    private func row(_ name: String, _ value: String) -> some View {
        GridRow { Text(name).foregroundStyle(.secondary); Text(value).textSelection(.enabled) }
    }
}
