# Format 1

Ein Repo besteht aus `repo.json` und den Dateien, auf die es verweist. Relative Adressen gelten ab `repo.json`.

```json
{
  "format": 1,
  "key": "<öffentlicher Ed25519-Schlüssel, 32 Byte, Base64>",
  "signature": "<Ed25519-Signatur, Base64>",
  "index": "<JSON als Text>"
}
```

Signiert werden die Bytes `macos-app-repo/1\n` gefolgt vom UTF-8-Text in `index`. Index und Signatur stehen in einer Datei,
damit nie ein neuer Index mit alter Signatur ausgeliefert wird.

## Index

| Feld | Pflicht | Bedeutung |
| --- | --- | --- |
| `name` | ja | Name des Repos, höchstens 100 Zeichen |
| `description`, `website` | nein | Angaben zum Repo |
| `sequence` | ja | steigt mit jeder Veröffentlichung, `macrepo.py` nimmt die Unixzeit |
| `apps` | ja | Liste der Apps |

**App:** `id` (Bundle-ID), `name`, `team` (Team-ID der Developer ID) und `releases` sind Pflicht. Freiwillig sind `summary`,
`description`, `category`, `icon` und `screenshots`.

**Release:** `version`, `build`, `url` (ZIP mit genau einer App), `size` in Byte, `sha256` in Kleinbuchstaben,
`minimumSystem` und `architectures` (`arm64`, `x86_64`) sind Pflicht. Freiwillig sind `date` (ISO 8601) und `notes`.

Der Store bietet den höchsten `build` an, der auf dem Mac läuft. `version` darf dabei nicht sinken. Enthält ein Eintrag
ungültige Angaben, lehnt der Store das ganze Repo ab.

## Adresse

`https://host/pfad` steht für `https://host/pfad/repo.json`. Mit `#key=<Schlüssel>` (Base64 oder Base64url) legt die Adresse
fest, welchen Schlüssel der Store erwartet.
