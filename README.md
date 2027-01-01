# noxeo Store

Ein App-Store für macOS mit offenen Repos, nach dem Vorbild von F-Droid: Apps finden, installieren und aktuell halten.
Jeder kann ein eigenes Repo betreiben.

## Installieren

Fertige Versionen liegen unter [Releases](https://github.com/dotcom84/noxeo-store/releases): ZIP laden, entpacken und
„noxeo Store“ in den Ordner „Programme“ ziehen. Benötigt macOS 26. Die App ist mit Developer ID signiert und von Apple
notarisiert.

> Früher Entwicklungsstand. Ist die Liste der Releases leer, gibt es noch keine fertige Version.

## Was er kann

- **Mehrere Repos:** aus dem [Verzeichnis](directory/repos.json) wählen oder eine Adresse eingeben. Der Store prüft sie schon
  beim Tippen und zeigt Name, Apps und Fingerabdruck.
- **Prüfung im Hintergrund:** auch wenn der Store geschlossen ist. launchd startet dafür kurz einen Prozess, der sich
  wieder beendet.
- **Menüleiste:** Symbol mit der Zahl offener Updates, auf Wunsch gleich nach dem Anmelden. Ein Klick zeigt Updates mit ihren Neuerungen und öffnet installierte Apps.
- **Aktualisiert sich selbst:** neue Versionen kommen aus den Releases dieses Projekts, geprüft wie jede andere App.
- **Sichere Updates:** Die alte Version bleibt unverändert, bis die neue vollständig geprüft ist. Läuft die App noch, wartet
  das Update, bis du sie beendest.

## Eigenes Repo

1. [Repo anlegen und Apps veröffentlichen](docs/REPO-ANLEGEN.md)
2. [Als Container betreiben](docs/CONTAINER.md)
3. [In CI/CD einbinden](docs/CI-CD.md)
4. [Ins Verzeichnis aufnehmen lassen](directory/README.md)

Das Format ist in [REPO-FORMAT.md](docs/REPO-FORMAT.md) beschrieben.

## Was der Store prüft

| Prüfung | Schützt vor |
| --- | --- |
| HTTPS und Ed25519-Signatur des Index mit dem beim Hinzufügen gemerkten Schlüssel | verändertem Server oder Netz |
| Index darf nicht älter sein als der zuletzt gesehene | Zurückspielen alter Stände |
| Größe und SHA-256 des Archivs | veränderten Downloads |
| Bundle-ID, Version und Build in der App | vertauschten Archiven |
| Developer ID mit der angegebenen Team-ID, Notarisierung durch Apple | fremd signierten oder ungeprüften Apps |
| Die installierte App muss vom selben Team stammen | Repos, die Apps anderer Entwickler ersetzen |

Der Store beurteilt nicht, was eine App tut. Füge nur Repos hinzu, deren Betreiber du vertraust. Beim Hinzufügen ohne
Schlüssel in der Adresse vertraust du dem Schlüssel, den der Server in diesem Moment nennt.

## Entwickeln

Benötigt macOS 26 und Xcode 26 oder neuer.

```bash
swift test
python3 -m pip install -r repo/requirements.txt && python3 repo/tests/test_macrepo.py
CONFIGURATION=debug scripts/build-app.sh   # dist/noxeo Store.app, erlaubt Repos auf http://127.0.0.1
scripts/e2e.sh                             # installiert und aktualisiert eine echte Test-App
```

### Version veröffentlichen

1. `CFBundleShortVersionString` und `CFBundleVersion` in `Support/Info.plist` erhöhen, in `CHANGELOG.md` einen Abschnitt
   `## <Version>` ergänzen und beides nach `main` bringen.
2. Auf dem Mac mit dem Zertifikat „Developer ID Application“ und angemeldetem `gh`:

```bash
NOTARY_PROFILE=<profil> scripts/release.sh
```

Das Skript baut, signiert, notarisiert und legt das Release mit ZIP, Prüfsumme und `update.json` an. Aus dieser Datei
erfahren installierte Stores von der neuen Version. `--dry-run` baut und packt nur.

`scripts/e2e.sh` braucht ein Zertifikat „Apple Development“ im Schlüsselbund.

## Lizenz

[MIT](LICENSE)
