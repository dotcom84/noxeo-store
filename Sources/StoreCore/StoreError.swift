import Foundation

public enum StoreError: LocalizedError, Equatable {
    case badAddress, insecureURL, unreachable, localNetworkDenied, badResponse(Int), tooLarge
    case notARepo, unsupportedFormat(Int), badRepoSignature, wrongRepoKey, outdatedIndex, badEntry(String), alreadyAdded(String)
    case hashMismatch, badArchive(String), wrongApp(String), codeSignature(String), otherDeveloper
    case notNewer, needsNewerSystem(String), needsAppleSilicon, noRelease, foreignApp, notPermitted, swapFailed(String)

    public var errorDescription: String? {
        switch self {
        case .badAddress: "Das ist keine vollständige Adresse."
        case .insecureURL: "Repos müssen über HTTPS erreichbar sein."
        case .unreachable: "Der Server antwortet nicht. Prüfe die Adresse und deine Verbindung."
        case .localNetworkDenied: "Das Repo liegt in deinem lokalen Netz, und macOS lässt den Store noch nicht darauf zugreifen."
        case .badResponse(404): "Unter dieser Adresse liegt kein Repo (Status 404)."
        case .badResponse(let code): "Der Server hat mit Status \(code) geantwortet."
        case .tooLarge: "Die Antwort des Servers ist größer als erlaubt."
        case .notARepo: "Unter dieser Adresse liegt kein App-Repo."
        case .unsupportedFormat(let v): "Das Repo nutzt Format \(v), das dieser Store noch nicht kennt. Bitte aktualisiere den Store."
        case .badRepoSignature: "Die Signatur des Repos ist ungültig."
        case .wrongRepoKey: "Das Repo ist mit einem anderen Schlüssel signiert als erwartet."
        case .outdatedIndex: "Der Server liefert einen älteren Stand als beim letzten Mal."
        case .badEntry(let why): "Das Repo enthält einen ungültigen Eintrag: \(why)"
        case .alreadyAdded(let name): "„\(name)“ hast du schon hinzugefügt."
        case .hashMismatch: "Die Prüfsumme des Downloads stimmt nicht."
        case .badArchive(let why): "Das Archiv ist unbrauchbar: \(why)"
        case .wrongApp(let why): "Das Archiv enthält nicht die erwartete App: \(why)"
        case .codeSignature(let why): "macOS bestätigt die Herkunft der App nicht: \(why)"
        case .otherDeveloper: "Die installierte App stammt von einem anderen Entwickler und wird nicht ersetzt."
        case .notNewer: "Es ist bereits dieselbe oder eine neuere Version installiert."
        case .needsNewerSystem(let v): "Diese Version benötigt macOS \(v) oder neuer."
        case .needsAppleSilicon: "Diese Version läuft nur auf Macs mit Apple Chip."
        case .noRelease: "Für diese App ist noch keine Version veröffentlicht."
        case .foreignApp: "Am Zielort liegt eine andere App."
        case .notPermitted: "macOS erlaubt dem Store nicht, diese App zu ändern. Aktiviere ihn unter Systemeinstellungen › Datenschutz & Sicherheit › App-Verwaltung."
        case .swapFailed(let why): "Die App ließ sich nicht ersetzen: \(why)"
        }
    }
}
