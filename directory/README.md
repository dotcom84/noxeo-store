# Verzeichnis öffentlicher Repos

Der Store zeigt die Einträge aus [repos.json](repos.json) unter „Repos“ zur Auswahl an.

## Eintrag vorschlagen

Ergänze deinen Eintrag am Ende von `repos.json` und öffne einen Pull Request:

```json
{
  "name": "Meine Apps",
  "description": "Ein Satz, worum es geht.",
  "url": "https://apps.example.org/repo.json",
  "key": "<Schlüssel, den macrepo.py check ausgibt>",
  "maintainer": "Name oder Organisation"
}
```

Eine automatische Prüfung ruft das Repo ab und vergleicht Signatur und Schlüssel.

## Bedingungen

- öffentlich über HTTPS erreichbar und mindestens eine App
- nur Apps, die du verbreiten darfst
- erreichbarer Betreiber

Die Aufnahme ist keine Prüfung der Apps. Ein geänderter Eintrag wirkt nur auf neue Nutzer: Wer das Repo schon hat, behält den
gemerkten Schlüssel.
