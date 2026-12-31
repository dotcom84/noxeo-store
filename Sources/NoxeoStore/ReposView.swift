import StoreCore
import SwiftUI

struct ReposView: View {
    @Environment(Model.self) private var model
    @State private var adding = false
    @State private var removing: Repo?

    var body: some View {
        List {
            Section("Deine Repos") {
                if model.repos.isEmpty { Text("Noch kein Repo hinzugefügt.").foregroundStyle(.secondary) }
                ForEach(model.repos) { repo in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(repo.name).font(.headline)
                            Text(repo.url.host() ?? repo.url.absoluteString).foregroundStyle(.secondary)
                            state(repo)
                        }
                        Spacer()
                        Toggle("\(repo.name) verwenden", isOn: Binding(get: { repo.enabled }, set: { model.setEnabled($0, repo) }))
                            .labelsHidden().toggleStyle(.switch)
                        Button("Entfernen", systemImage: "trash") { removing = repo }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                    .padding(.vertical, 6)
                }
                .onMove(perform: model.move)
            }
            Section("Verzeichnis") {
                if model.directory.isEmpty { Text("Im Verzeichnis steht noch kein Repo.").foregroundStyle(.secondary) }
                if let problem = model.directoryProblem {
                    Label("Zeigt die mitgelieferte Liste. \(problem)", systemImage: "wifi.slash").foregroundStyle(.secondary)
                }
                ForEach(model.directory) { entry in DirectoryRow(entry: entry) }
            }
        }
        .navigationTitle("Repos")
        .toolbar { Button("Repo hinzufügen", systemImage: "plus") { adding = true }.labelStyle(.titleAndIcon) }
        .sheet(isPresented: $adding) { AddRepoSheet() }
        .confirmationDialog("„\(removing?.name ?? "")“ entfernen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { repo in
            Button("Entfernen", role: .destructive) { model.remove(repo) }
        } message: { _ in Text("Installierte Apps bleiben auf dem Mac, bekommen aber keine Updates mehr.") }
    }

    @ViewBuilder private func state(_ repo: Repo) -> some View {
        if !repo.enabled { Text("Pausiert").font(.callout).foregroundStyle(.secondary) }
        else if let problem = model.problems[repo.key] {
            Label(problem.localizedDescription, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
            if problem as? StoreError == .localNetworkDenied { LocalNetworkButton().controlSize(.small) }
        } else if let index = model.indexes[repo.key] {
            Label(index.apps.count == 1 ? "1 App" : "\(index.apps.count) Apps", systemImage: "checkmark.seal.fill")
                .font(.callout).foregroundStyle(.green)
        }
    }
}

private struct DirectoryRow: View {
    @Environment(Model.self) private var model
    let entry: Directory.Entry
    @State private var busy = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).font(.headline)
                Text(entry.description)
                Text("Von \(entry.maintainer) · \(entry.url.host() ?? "")").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if model.isAdded(entry) { Label("Hinzugefügt", systemImage: "checkmark").foregroundStyle(.secondary) }
            else if busy { ProgressView().controlSize(.small) }
            else { Button("Hinzufügen") { Task { busy = true; await model.add(entry); busy = false } } }
        }
        .padding(.vertical, 6)
    }
}

struct LocalNetworkButton: View {
    @Environment(\.openURL) private var openURL
    var body: some View {
        Button("Zugriff erlauben …") {
            openURL(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!)
        }
    }
}

/// Checks while typing: the result under the field always belongs to the text in it.
struct AddRepoSheet: View {
    enum Check: Equatable { case empty, running, valid(Inspection), invalid(StoreError?, String) }

    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var check: Check = .empty
    @State private var attempt = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Repo hinzufügen").font(.title2.bold())
            TextField("Adresse", text: $text, prompt: Text("apps.beispiel.de"))
                .textFieldStyle(.roundedBorder).controlSize(.large).focused($focused).onSubmit(add)
            result.frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Hinzufügen", action: add).keyboardShortcut(.defaultAction).disabled(!isValid)
            }
        }
        .padding(24).frame(width: 520)
        .onAppear { focused = true }
        .task(id: "\(attempt) \(text)") { await run() }
    }

    private var isValid: Bool { if case .valid = check { true } else { false } }

    @ViewBuilder private var result: some View {
        switch check {
        case .empty: Text("Füge die Adresse ein, die der Betreiber des Repos nennt.").foregroundStyle(.secondary)
        case .running: HStack { ProgressView().controlSize(.small); Text("Prüfe Adresse …").foregroundStyle(.secondary) }
        case .invalid(let error, let why):
            VStack(alignment: .leading, spacing: 10) {
                Label(why, systemImage: "xmark.circle.fill").foregroundStyle(.red)
                HStack {
                    if error == .localNetworkDenied { LocalNetworkButton() }
                    Button("Erneut prüfen") { attempt += 1 }
                }
            }
        case .valid(let found):
            VStack(alignment: .leading, spacing: 8) {
                Label("Gültiges Repo", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Text(found.index.name).font(.headline)
                if let text = found.index.description { Text(text).foregroundStyle(.secondary) }
                Text(found.index.apps.isEmpty ? "Noch keine Apps" : found.index.apps.prefix(6).map(\.name).formatted(.list(type: .and)))
                Text("Fingerabdruck: \(found.fingerprint)").font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    private func run() async {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { check = .empty; return }
        check = .running
        do {
            try await Task.sleep(for: .milliseconds(400))
            let found = try await model.inspect(text)
            try Task.checkCancellation()
            check = .valid(found)
        } catch {
            if !Task.isCancelled { check = .invalid(error as? StoreError, error.localizedDescription) }
        }
    }

    private func add() {
        guard case .valid(let found) = check else { return }
        model.add(found)
        dismiss()
    }
}
