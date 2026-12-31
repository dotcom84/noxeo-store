# Repo anlegen

Ein Repo ist ein Ordner auf einem beliebigen Webserver mit HTTPS: eine signierte `repo.json` und die Archive der Apps.
Das Werkzeug `repo/macrepo.py` erzeugt beides. Es läuft unter macOS und Linux mit Python 3.11 oder neuer.

Du hast zwei Möglichkeiten:

- **Statisch:** Du erzeugst den Ordner selbst oder in CI und lädst ihn hoch, etwa zu GitHub Pages. Weiter unten beschrieben.
- **Container:** Ein kleiner Server nimmt Apps aus CI entgegen, signiert und liefert aus. Siehe [CONTAINER.md](CONTAINER.md).

## Voraussetzungen an deine App

- signiert mit „Developer ID Application“, mit Hardened Runtime
- von Apple notarisiert, Ticket angeheftet
- `CFBundleShortVersionString`, `CFBundleVersion` und `LSMinimumSystemVersion` bestehen aus Zahlen und Punkten
- `CFBundleVersion` steigt mit jeder Veröffentlichung

```bash
ditto -c -k --keepParent MeineApp.app upload.zip
xcrun notarytool submit upload.zip --keychain-profile PROFIL --wait
xcrun stapler staple MeineApp.app
ditto -c -k --sequesterRsrc --keepParent MeineApp.app MeineApp.zip   # nach dem Anheften neu packen
```

## Anlegen und veröffentlichen

```bash
pip install -r repo/requirements.txt
python3 repo/macrepo.py init --name "Meine Apps" --description "Mac-Apps von mir"
python3 repo/macrepo.py add MeineApp.zip --notes "Schnellerer Start"
```

Name, Version, Icon, Team-ID und Systemanforderung liest das Werkzeug aus der App. Danach liegt unter `data/`:

| Pfad | Inhalt |
| --- | --- |
| `data/public/` | alles für den Webserver, nur diesen Ordner hochladen |
| `data/config.json` | Name des Repos und Texte zu den Apps |
| `data/releases/` | Angaben zu den veröffentlichten Versionen |
| `data/signing.key` | **geheimer Schlüssel** |

**Sichere `signing.key`.** Ohne ihn kannst du keine Updates mehr veröffentlichen, und alle Nutzer müssen das Repo neu
hinzufügen. Wer ihn hat, kann einen Index in deinem Namen signieren.

## Texte und Bilder

Trage sie in `data/config.json` unter der Bundle-ID ein und führe danach `macrepo.py build` aus. Bilder legst du in
`data/public/` ab. Alle Felder sind freiwillig.

```json
{
  "name": "Meine Apps",
  "description": "Mac-Apps von mir",
  "website": "https://example.org",
  "apps": {
    "org.example.app": {
      "summary": "Ein Satz für die Liste.",
      "description": "Mehrere Sätze für die App-Seite.",
      "category": "Produktivität",
      "screenshots": ["bilder/app-1.png"]
    }
  }
}
```

## Prüfen und weitergeben

```bash
python3 repo/macrepo.py check https://apps.example.org
python3 repo/macrepo.py address https://apps.example.org
```

`address` gibt die Adresse mit deinem Schlüssel aus (`https://apps.example.org#key=…`). Gib sie so weiter: Dann merkt der
Store auch beim ersten Hinzufügen, wenn jemand den Server ausgetauscht hat.

Es bleiben die letzten drei Versionen je App erhalten. `--keep` ändert das.
