import CryptoKit
import Foundation
import Testing
@testable import StoreCore

private let key = Curve25519.Signing.PrivateKey()
private let system = OperatingSystemVersion(majorVersion: 26, minorVersion: 1, patchVersion: 0)

private func release(_ version: String, _ build: String, minimum: String = "14.0") -> RepoRelease {
    RepoRelease(version: version, build: build, url: "a.zip", size: 1, sha256: String(repeating: "a", count: 64),
                minimumSystem: minimum, architectures: ["arm64", "x86_64"])
}
private func app(_ id: String = "org.example.app", team: String = "ABCDE12345", releases: [RepoRelease] = [release("2.0", "2")]) -> RepoApp {
    RepoApp(id: id, name: "Beispiel", team: team, releases: releases)
}
private func index(_ apps: [RepoApp], sequence: Int = 1) -> RepoIndex { RepoIndex(name: "Test", sequence: sequence, apps: apps) }
private func envelope(_ index: RepoIndex, tamper: Bool = false) throws -> Data {
    let text = String(decoding: try JSONEncoder().encode(index), as: UTF8.self)
    let signature = try key.signature(for: Data(("macos-app-repo/1\n" + text).utf8))
    return try JSONEncoder().encode(Envelope(format: 1, key: key.publicKey.rawRepresentation.base64EncodedString(),
        signature: signature.base64EncodedString(), index: tamper ? text.replacing("Beispiel", with: "Falsch") : text))
}
private func repo(_ name: String) -> Repo { Repo(url: URL(string: "https://\(name).example/r/repo.json")!, key: name, name: name) }
private func installed(_ version: String, _ build: String, team: String? = "ABCDE12345") -> Installed {
    Installed(url: URL(filePath: "/Applications/Beispiel.app"), version: version, build: build, team: team)
}

@Test func versions() {
    #expect(Version("1.10")! > Version("1.9")!)
    #expect(Version("1.0.0")! == Version("1")!)
    #expect(Version("1.x") == nil && Version("") == nil && Version("1..2") == nil && Version("-1") == nil)
}

@Test func signedIndex() throws {
    let data = try envelope(index([app()]))
    let opened = try Envelope.open(data, expectedKey: nil)
    #expect(opened.index.apps.first?.name == "Beispiel")
    #expect(throws: StoreError.wrongRepoKey) { try Envelope.open(data, expectedKey: "anderer") }
    #expect(throws: StoreError.badRepoSignature) { try Envelope.open(envelope(index([app()]), tamper: true), expectedKey: nil) }
    #expect(throws: StoreError.notARepo) { try Envelope.open(Data("<html>".utf8), expectedKey: nil) }
    #expect(throws: StoreError.unsupportedFormat(2)) { try Envelope.open(Data(#"{"format":2}"#.utf8), expectedKey: nil) }
}

@Test func invalidEntries() throws {
    var zero = release("1", "1"); zero.size = 0
    for bad in [index([app(), app()]), index([app("a\" or anchor apple")]), index([app(team: "kurz")]), index([app(releases: [zero])]),
                index([app(releases: [release("x", "1")])]), index([], sequence: 0)] {
        #expect(throws: StoreError.self) { try Envelope.open(envelope(bad), expectedKey: nil) }
    }
}

@Test func addresses() throws {
    for text in ["example.org/apps", " https://example.org/apps/ ", "https://example.org/apps/repo.json"] {
        #expect(try RepoAddress(text).url.absoluteString == "https://example.org/apps/repo.json")
    }
    let raw = Data(repeating: 0xFB, count: 32).base64EncodedString()
    let safe = raw.replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    #expect(try RepoAddress("example.org#key=" + safe).key == raw)
    #expect(throws: StoreError.insecureURL) { try RepoAddress("http://example.org") }
    for text in ["", "beispiel", "example.", "https://user:pw@example.org", "example.org#key=abc"] {
        #expect(throws: StoreError.badAddress, "\(text)") { try RepoAddress(text) }
    }
}

@Test func newestCompatibleRelease() {
    let value = app(releases: [release("3.0", "10", minimum: "99.0"), release("2.0", "9"), release("1.0", "8")])
    #expect(value.release(system: system)?.version == "2.0")
    #expect(value.latest?.version == "3.0")
}

@Test func updates() {
    #expect(release("1.1", "3").isNewer(than: installed("1.0", "2")))
    #expect(!release("1.0", "2").isNewer(than: installed("1.0", "2")))
    #expect(!release("0.9", "3").isNewer(than: installed("1.0", "2")))
    #expect(!Offer(app: app(), repo: repo("a"), installed: installed("1.0", "1", team: "ZZZZZ99999")).hasUpdate)
    #expect(!Offer(app: app(), repo: repo("a"), installed: installed("1.0", "1", team: nil)).hasUpdate)
}

@Test func severalRepos() {
    let list = [(repo: repo("a"), index: index([app()])), (repo: repo("b"), index: index([app()])),
                (repo: repo("c"), index: index([app(team: "ZZZZZ99999")]))]
    let id = "org.example.app"
    #expect(Offer.merge(list, origins: [:]) { _ in nil }.map(\.repo.name) == ["a"])
    #expect(Offer.merge(list, origins: [id: "b"]) { _ in installed("1.0", "1") }.map(\.repo.name) == ["b"])
    // The installed app's developer beats everything else.
    #expect(Offer.merge(list, origins: [id: "a"]) { _ in installed("1.0", "1", team: "ZZZZZ99999") }.map(\.repo.name) == ["c"])
}

@Test func announcesOnce() {
    let offer = Offer(app: app(), repo: repo("a"), installed: installed("1.0", "1"))
    #expect(Offer.unannounced([offer], announced: [:]).count == 1)
    #expect(Offer.unannounced([offer], announced: [offer.id: "2"]).isEmpty)
}

@Test func schedule() {
    let now = Date.now, schedule = Schedule(hours: 4)
    #expect(schedule.isDue(last: nil, now: now))
    #expect(!schedule.isDue(last: now.addingTimeInterval(-3 * 3600), now: now))
    #expect(schedule.isDue(last: now.addingTimeInterval(-4 * 3600 + 5), now: now))
    #expect(schedule.isDue(last: now.addingTimeInterval(3600), now: now), "Uhr wurde zurückgestellt")
}

@Test func repoListRoundTrip() throws {
    let list = RepoList(file: URL.temporaryDirectory.appending(path: UUID().uuidString + "/repos.json"))
    defer { try? FileManager.default.removeItem(at: list.file.deletingLastPathComponent()) }
    #expect(try list.load().isEmpty)
    try list.save([repo("a"), repo("b")])
    #expect(try list.load().map(\.name) == ["a", "b"])
}

@Test func selfUpdate() throws {
    let source = URL(string: "https://github.com/x/y/releases/latest/download/update.json")!
    let own = installed("1.0", "1")
    let offer = { (app: RepoApp, own: Installed) in
        try SelfUpdate.offer(JSONEncoder().encode(app), from: source, own: own, identifier: "org.example.app")
    }
    #expect(try offer(app(), own).hasUpdate)
    #expect(try !offer(app(), installed("2.0", "2")).hasUpdate)
    #expect(throws: StoreError.wrongApp("org.example.other")) { try offer(app("org.example.other"), own) }
    #expect(throws: StoreError.otherDeveloper) { try offer(app(team: "ZZZZZ99999"), own) }
    #expect(throws: StoreError.otherDeveloper) { try offer(app(), installed("1.0", "1", team: nil)) }
    // Only from an install folder; macOS runs a freshly downloaded copy from a read-only place.
    #expect(SelfUpdate.own(URL(filePath: "/private/tmp/AppTranslocation/x/d/noxeo Store.app"), identifier: "org.example.app") == nil)
}
