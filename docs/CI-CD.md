# Repo in CI/CD einbinden

Nach dem Signieren und Notarisieren bleibt ein Schritt: die gepackte App veröffentlichen.

## Upload zum Container

`repo/publish.sh` braucht nur `curl` und `base64`:

```bash
export REPO_URL=https://apps.example.org
export REPO_UPLOAD_TOKEN=…            # als Geheimnis in der CI hinterlegen
repo/publish.sh MeineApp.zip NEUIGKEITEN.md
```

Der Server liest die App, prüft sie und signiert den Index neu.

| Antwort | Bedeutung |
| --- | --- |
| 200 `published` | veröffentlicht |
| 200 `already-published` | dieses Archiv ist schon da, der Schritt darf also wiederholt werden |
| 401 | Token fehlt oder ist falsch |
| 409 | gerade läuft ein anderer Upload |
| 422 | App abgelehnt, der Grund steht in der Antwort |

Ablehnungsgründe sind etwa ein fehlendes Notarisierungsticket, ein Build, der nicht steigt, oder eine andere Team-ID als
bisher.

**GitHub Actions**, nach dem Notarisieren:

```yaml
- name: Im App-Repo veröffentlichen
  env:
    REPO_URL: https://apps.example.org
    REPO_UPLOAD_TOKEN: ${{ secrets.REPO_UPLOAD_TOKEN }}
  run: ./publish.sh MeineApp.zip NEUIGKEITEN.md
```

In **Gitea Actions** funktioniert derselbe Schritt. In **GitLab CI**:

```yaml
publish:
  stage: deploy
  rules: [{ if: $CI_COMMIT_TAG }]
  variables: { REPO_URL: "https://apps.example.org" }
  script: ./publish.sh MeineApp.zip NEUIGKEITEN.md
```

## Ohne Server: GitHub Pages

Ein vollständiger Workflow liegt in [examples/github-pages.yml](examples/github-pages.yml). Er veröffentlicht die Archive aus
GitHub-Releases in einem Repo auf GitHub Pages. Den Schlüssel erzeugst du einmal lokal mit `macrepo.py init` und hinterlegst
den Inhalt von `data/signing.key` als Geheimnis `MACREPO_KEY`.

## Geheimnisse schützen

- Das Upload-Token darf Apps veröffentlichen, aber den Schlüssel nicht lesen. Der Store verlangt trotzdem eine gültige
  Developer ID und Notarisierung.
- Gib Geheimnisse nur geschützten Tags oder Umgebungen, nie Läufen aus fremden Pull Requests.
