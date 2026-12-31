import AppKit
import Foundation
import Security

public struct Installed: Sendable, Equatable {
    public var url: URL
    public var version: String
    public var build: String
    /// Developer team from the code signature; nil if unsigned.
    public var team: String?
}

// In an extension, so the memberwise initializer stays available to tests.
extension Installed {

    static func info(_ bundle: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: bundle.appending(path: "Contents/Info.plist"))
        return try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
    }

    public init?(bundle: URL, identifier: String) {
        // Read from disk: Bundle caches and would keep reporting the version from before an update.
        guard let info = try? Self.info(bundle), info["CFBundleIdentifier"] as? String == identifier,
              let version = info["CFBundleShortVersionString"] as? String,
              let build = info["CFBundleVersion"] as? String else { return nil }
        (self.url, self.version, self.build, team) = (bundle, version, build, Self.team(of: bundle))
    }

    static func team(of bundle: URL) -> String? {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Only looks in the given folders, so a build folder or a disk image never counts as installed.
    public static func find(_ identifier: String, in folders: [URL]) -> Installed? {
        for folder in folders {
            let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for item in items where item.pathExtension == "app" {
                if let app = Installed(bundle: item, identifier: identifier) { return app }
            }
        }
        return nil
    }

    public static var folders: [URL] {
        [URL(filePath: "/Applications"), URL.homeDirectory.appending(path: "Applications")]
    }

    public static func isRunning(_ identifier: String) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains { !$0.isTerminated }
    }
}
