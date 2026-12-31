import Foundation
import Testing
@testable import StoreCore

/// Real signed apps, a real repo server and real swaps. Started by scripts/e2e.sh.
#if DEBUG
private let environment = ProcessInfo.processInfo.environment

@Suite(.serialized, .enabled(if: environment["E2E_URL"] != nil))
struct EndToEnd {
    let client = Client()
    let folder = URL(filePath: environment["E2E_FOLDER"] ?? "/nonexistent")

    func offer(_ path: String) async throws -> Offer {
        let found = try await client.inspect(RepoAddress(environment["E2E_URL"]! + path), known: [])
        return try #require(Offer.merge([(found.repo, found.index)], origins: [:]) { Installed.find($0, in: [folder]) }.first)
    }

    @Test func fullCycle() async throws {
        let installer = Installer(client: client, signing: .development)
        let first = try await offer("/v1")
        #expect(first.installed == nil)
        #expect(try await installer.install(first, folder: folder).version == "1.0")

        let update = try await offer("/v2")
        #expect(update.hasUpdate)

        // Notarization is required by default, and a development build has none.
        await #expect(throws: StoreError.self) { try await Installer(client: client).install(update, folder: folder) }
        #expect(try await offer("/v2").installed?.version == "1.0")

        // Changed download: hash differs, the old version stays.
        let tampered = try await offer("/tampered")
        await #expect(throws: StoreError.hashMismatch) { try await installer.install(tampered, folder: folder) }
        #expect(try await offer("/v2").installed?.version == "1.0")

        // While the app runs the update waits; it goes through once the app has quit.
        let opener = Process()
        opener.executableURL = URL(filePath: "/usr/bin/open")
        opener.arguments = ["-g", folder.appending(path: "Store Testapp.app").path]
        try opener.run()
        opener.waitUntilExit()
        try await Task.sleep(for: .seconds(1))
        #expect(Installed.isRunning(update.id))
        let waited = Flag()
        let result = try await installer.install(update, folder: folder, report: { if $0 == .waitingForQuit { waited.set() } })
        #expect(waited.value)
        #expect(result.version == "2.0")

        let old = try await offer("/v1")
        await #expect(throws: StoreError.notNewer) { try await installer.install(old, folder: folder) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("Store Testapp") } == ["Store Testapp.app"])
    }

    @Test(.enabled(if: environment["E2E_NOTARIZED_APP"] != nil)) func notarizedApp() throws {
        let app = URL(filePath: environment["E2E_NOTARIZED_APP"]!)
        let id = try #require(try Installed.info(app)["CFBundleIdentifier"] as? String)
        let team = try #require(Installed(bundle: app, identifier: id)?.team)
        try Verifier.checkCode(app, bundleIdentifier: id, team: team)
        #expect(throws: StoreError.self) { try Verifier.checkCode(app, bundleIdentifier: id, team: "ZZZZZ99999") }
        #expect(throws: StoreError.self) { try Verifier.checkCode(app, bundleIdentifier: "org.example.other", team: team) }
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var value: Bool { lock.withLock { on } }
    func set() { lock.withLock { on = true } }
}
#endif
