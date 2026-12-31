# Repo als Container betreiben

Der Container liefert das Repo aus und nimmt neue Versionen per Upload an. Beim ersten Start erzeugt er den Schlüssel.

```bash
cd repo
echo "REPO_UPLOAD_TOKEN=$(openssl rand -hex 32)" > .env
docker compose up -d --build
docker compose logs repo      # zeigt den öffentlichen Schlüssel
```

Passe vorher Name und Beschreibung in `repo/compose.yml` an. Sie gelten nur für den ersten Start, danach zählt
`/data/config.json`.

## HTTPS davor

Der Store akzeptiert nur HTTPS. Der Container spricht HTTP und lauscht deshalb nur auf `127.0.0.1:8080`. Mit Caddy genügt:

```caddyfile
apps.example.org {
	reverse_proxy 127.0.0.1:8080
}
```

Bei nginx musst du große Uploads erlauben:

```nginx
location / {
    proxy_pass http://127.0.0.1:8080;
    client_max_body_size 4g;
    proxy_request_buffering off;
    proxy_read_timeout 300s;
}
```

Prüfe danach mit `python3 macrepo.py check https://apps.example.org`.

## Einstellungen

| Variable | Bedeutung |
| --- | --- |
| `REPO_UPLOAD_TOKEN` | Geheimnis für Uploads. Fehlt es, sind Uploads aus |
| `REPO_UPLOAD_TOKEN_FILE` | dasselbe aus einer Datei, etwa einem Docker Secret |
| `REPO_NAME`, `REPO_DESCRIPTION`, `REPO_WEBSITE` | Angaben für den ersten Start |
| `MACREPO_KEEP` | aufbewahrte Versionen je App, Vorgabe 3 |
| `MACREPO_KEY` | geheimer Schlüssel (Base64), falls er nicht im Volume liegen soll |

## Sichern

Alles liegt im Volume `/data`. Am wichtigsten ist der Schlüssel:

```bash
docker compose cp repo:/data/signing.key ./signing.key
```

Bewahre die Kopie an einem sicheren Ort auf und nicht in Git.

## Texte ändern

```bash
docker compose cp repo:/data/config.json .
docker compose cp config.json repo:/data/config.json
docker compose exec repo python /app/macrepo.py build
```

## Im lokalen Netz

Liegt dein Repo zu Hause hinter einer privaten Adresse, fragt macOS beim ersten Zugriff, ob der Store Geräte im lokalen
Netzwerk erreichen darf. Ohne diese Erlaubnis bleibt das Repo dort unerreichbar, auch für die Hintergrundprüfung.
