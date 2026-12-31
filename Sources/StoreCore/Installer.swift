import Darwin
import Foundation

public enum Stage: Sendable, Equatable {
    case downloading(Double), verifying, waitingForQuit, replacing
}

public struct Installer: Sendable {
    let client: Client
    let signing: Verifier.Signing

    public init(client: Client, signing: Verifier.Signing = .notarizedDeveloperID) {
        (self.client, self.signing) = (client, signing)
    }

    /// Downloads, verifies everything, waits until the app has quit and swaps it in one step.
    /// `mayReplace` replaces the check whether the app has quit; the store uses it for its own bundle.
    /// Until that step the installed version is untouched. Cancelling is safe at any point before it.
    @discardableResult
    public func install(_ offer: Offer, folder: URL = URL(filePath: "/Applications"),
                        mayReplace: (@Sendable () async -> Bool)? = nil,
                        report: @escaping @Sendable (Stage) -> Void = { _ in }) async throws -> Installed {
        guard let release = offer.release else {
            try offer.app.latest?.checkSystem()
            throw StoreError.noRelease
        }
        guard !offer.conflict else { throw StoreError.otherDeveloper }
        guard let address = offer.resolve(release.url) else { throw StoreError.badEntry(offer.app.name) }
        if let installed = offer.installed, !release.isNewer(than: installed) { throw StoreError.notNewer }

        let files = FileManager.default
        // On the target's volume, because the final swap is a rename.
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: offer.installed?.url ?? folder, create: true)
        defer { try? files.removeItem(at: staging) }

        let archive = staging.appending(path: "archive.zip")
        report(.downloading(0))
        try await client.download(address, size: release.size, to: archive) { report(.downloading($0)) }
        report(.verifying)
        try Verifier.checkArchive(archive, release: release)
        let new = try Self.extract(archive, into: staging.appending(path: "content"))
        try Verifier.checkInfo(new, id: offer.id, release: release)
        try Verifier.checkCode(new, bundleIdentifier: offer.id,
                               team: offer.app.team, signing: signing)

        let ready = mayReplace ?? { !Installed.isRunning(offer.id) }
        while !(await ready()) {
            report(.waitingForQuit)
            try await Task.sleep(for: .milliseconds(300))
        }
        try Task.checkCancellation()
        report(.replacing)
        let target = offer.installed?.url ?? folder.appending(path: new.lastPathComponent)
        try Self.place(new, at: target, app: offer.app, release: release)
        guard let result = Installed(bundle: target, identifier: offer.id) else {
            throw StoreError.swapFailed("Die neue Version ist nicht lesbar.")
        }
        return result
    }

    static func extract(_ archive: URL, into folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ditto = Process()
        ditto.executableURL = URL(filePath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, folder.path]
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw StoreError.badArchive("nicht entpackbar") }
        let items = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey])
            .filter { $0.lastPathComponent != "__MACOSX" }
        guard items.count == 1, let app = items.first, app.pathExtension == "app",
              try app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw StoreError.badArchive("es muss genau eine App enthalten")
        }
        return app
    }

    /// Update: atomic exchange, the old version ends up in staging. First install: rename that never overwrites.
    static func place(_ new: URL, at target: URL, app: RepoApp, release: RepoRelease) throws {
        let exists = FileManager.default.fileExists(atPath: target.path)
        if exists {
            // Look again: the app may have been replaced since the feed was read.
            guard let current = Installed(bundle: target, identifier: app.id) else { throw StoreError.foreignApp }
            guard current.team == app.team else { throw StoreError.otherDeveloper }
            guard release.isNewer(than: current) else { throw StoreError.notNewer }
        }
        guard renamex_np(new.path, target.path, UInt32(exists ? RENAME_SWAP : RENAME_EXCL)) == 0 else {
            let code = errno
            // App Management (TCC) reports EPERM for apps of other developers.
            throw code == EPERM ? StoreError.notPermitted : StoreError.swapFailed(String(cString: strerror(code)))
        }
    }
}
