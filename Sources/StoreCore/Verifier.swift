import CryptoKit
import Foundation
import Security

public enum Verifier {
    /// The hash comes from the signed index, so it also proves the archive's origin.
    public static func checkArchive(_ file: URL, release: RepoRelease) throws {
        let data = try Data(contentsOf: file, options: .alwaysMapped)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard Int64(data.count) == release.size, digest == release.sha256 else { throw StoreError.hashMismatch }
    }

    public static func checkInfo(_ bundle: URL, id: String, release: RepoRelease) throws {
        let info = try Installed.info(bundle)
        for (key, expected) in [("CFBundleIdentifier", id),
                                ("CFBundleShortVersionString", release.version),
                                ("CFBundleVersion", release.build)] {
            let found = info[key] as? String
            guard found == expected else { throw StoreError.wrongApp("\(key) ist \(found ?? "leer")") }
        }
    }

    public enum Signing: Sendable {
        /// Developer ID of the team named in the index plus Apple's notarization ticket.
        case notarizedDeveloperID
        #if DEBUG
        /// Local end-to-end tests with an "Apple Development" certificate. Not compiled into release builds.
        case development
        #endif
    }

    static func requirement(_ signing: Signing, bundleIdentifier: String, team: String) throws -> String {
        // Both values go into requirement source text: allow nothing that could end the string literal.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        for value in [bundleIdentifier, team] {
            guard !value.isEmpty, value.unicodeScalars.allSatisfy(allowed.contains) else {
                throw StoreError.codeSignature("ungültige Kennung")
            }
        }
        let base = "anchor apple generic and identifier \"\(bundleIdentifier)\" and certificate leaf[subject.OU] = \"\(team)\""
        switch signing {
        case .notarizedDeveloperID:
            return base + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
                + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and notarized"
        #if DEBUG
        case .development: return base
        #endif
        }
    }

    public static func checkCode(_ bundle: URL, bundleIdentifier: String, team: String,
                                 signing: Signing = .notarizedDeveloperID) throws {
        let text = try requirement(signing, bundleIdentifier: bundleIdentifier, team: team)
        var code: SecStaticCode?
        var requirement: SecRequirement?
        try check(SecStaticCodeCreateWithPath(bundle as CFURL, [], &code))
        try check(SecRequirementCreateWithString(text as CFString, [], &requirement))
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        try check(SecStaticCodeCheckValidity(code!, flags, requirement))
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw StoreError.codeSignature(SecCopyErrorMessageString(status, nil) as String? ?? "Fehler \(status)")
        }
    }
}
