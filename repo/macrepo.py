#!/usr/bin/env python3
"""Create, sign and serve an app repo for macOS (format: docs/REPO-FORMAT.md).

  macrepo.py init  --name "My apps"      key and settings
  macrepo.py add   App.zip --notes TEXT  check a notarized app and publish it
  macrepo.py build                       sign repo.json again, e.g. after editing config.json
  macrepo.py serve                       static files plus uploads from CI (container)
  macrepo.py address https://host/path   address with key, ready to paste into the store
  macrepo.py check https://host/path     is this a valid repo?

Everything lives in one folder (--data, default ./data): signing.key and config.json are private,
only public/ belongs on a web server.
"""
import argparse
import base64
import contextlib
import datetime
import fcntl
import hashlib
import hmac
import http.server
import json
import mimetypes
import os
from pathlib import Path
import plistlib
import re
import shutil
import struct
import sys
import tempfile
import threading
import time
import urllib.parse
import urllib.request
import zipfile

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

CONTEXT = b"macos-app-repo/1\n"
ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9.\-]{1,154}")
TEAM = re.compile(r"[A-Z0-9]{10}")
NUMBER = re.compile(r"[0-9]{1,9}(\.[0-9]{1,9}){0,4}")
MAX_ARCHIVE = 4 * 1024**3
MAX_INDEX = 16 * 1024**2
ARCHITECTURES = {0x0100000C: "arm64", 0x01000007: "x86_64"}


class Rejected(Exception):
    """The input is wrong; the message may be shown to the caller."""


def version_key(text):
    parts = [int(part) for part in text.split(".")]
    while parts and parts[-1] == 0:
        parts.pop()
    return parts


# --- reading an app ---------------------------------------------------------------------------------

def slices(binary):
    """(architecture, Mach-O bytes) for every slice of a thin or universal binary."""
    magic = struct.unpack_from(">I", binary)[0]
    if magic in (0xCAFEBABE, 0xCAFEBABF):
        wide = magic == 0xCAFEBABF
        for index in range(min(struct.unpack_from(">I", binary, 4)[0], 16)):
            if wide:
                cpu, _, offset, size = struct.unpack_from(">IIQQ", binary, 8 + index * 32)
            else:
                cpu, _, offset, size = struct.unpack_from(">IIII", binary, 8 + index * 20)
            yield ARCHITECTURES.get(cpu), binary[offset:offset + size]
    else:
        yield ARCHITECTURES.get(struct.unpack_from("<I", binary, 4)[0]), binary


def team_of(macho):
    """Team ID from the embedded code signature. The store verifies the signature itself on the Mac."""
    if struct.unpack_from("<I", macho)[0] != 0xFEEDFACF:
        raise Rejected("Das Programm ist kein 64-Bit-Mach-O")
    position = 32
    for _ in range(struct.unpack_from("<I", macho, 16)[0]):
        command, size = struct.unpack_from("<II", macho, position)
        if command == 0x1D:  # LC_CODE_SIGNATURE
            start = struct.unpack_from("<I", macho, position + 8)[0]
            for index in range(struct.unpack_from(">I", macho, start + 8)[0]):
                blob = start + struct.unpack_from(">I", macho, start + 16 + index * 8)[0]
                if struct.unpack_from(">I", macho, blob)[0] == 0xFADE0C02:  # code directory
                    if struct.unpack_from(">I", macho, blob + 8)[0] < 0x20200:
                        return None
                    offset = struct.unpack_from(">I", macho, blob + 48)[0]
                    return macho[blob + offset:macho.index(b"\0", blob + offset)].decode() if offset else None
        if size < 8:
            break
        position += size
    return None


def icon_png(icns):
    """Best PNG up to 512 px inside an .icns file."""
    found, position = {}, 8
    while position + 8 <= len(icns):
        kind, size = icns[position:position + 4].decode("latin-1"), struct.unpack_from(">I", icns, position + 4)[0]
        if size < 8:
            break
        data = icns[position + 8:position + size]
        if data.startswith(b"\x89PNG"):
            found[kind] = data
        position += size
    return next((found[kind] for kind in ("ic09", "ic14", "ic08", "ic13", "ic07", "ic10") if kind in found), None)


def inspect(path, allow_unnotarized=False):
    """Facts about the app in a ZIP, read from the app itself so nobody has to type them."""
    try:
        with zipfile.ZipFile(path) as archive:
            names = archive.namelist()
            roots = {name.split("/", 1)[0] for name in names} - {"__MACOSX"}
            if len(roots) != 1 or not (root := next(iter(roots))).endswith(".app"):
                raise Rejected("Das ZIP muss genau eine App enthalten (ditto -c -k --keepParent App.app App.zip)")
            contents = root + "/Contents/"
            info = plistlib.loads(archive.read(contents + "Info.plist"))
            binary = archive.read(contents + "MacOS/" + info["CFBundleExecutable"])
            icon = str(info.get("CFBundleIconFile") or "")
            icon = contents + "Resources/" + icon.removesuffix(".icns") + ".icns"
            image = icon_png(archive.read(icon)) if icon in names else None
            stapled = contents + "CodeResources" in names
        parts = list(slices(binary))
        teams = {team_of(part) for _, part in parts}
    except (KeyError, ValueError, IndexError, struct.error, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        raise Rejected(f"Die App ist nicht lesbar: {error}") from None
    if len(teams) != 1 or not TEAM.fullmatch(team := next(iter(teams)) or ""):
        raise Rejected("Die App ist nicht mit einer Developer ID signiert")
    if not stapled and not allow_unnotarized:
        raise Rejected("Der App fehlt das Notarisierungsticket (xcrun stapler staple App.app, danach neu packen)")
    facts = {"id": str(info.get("CFBundleIdentifier", "")), "version": str(info.get("CFBundleShortVersionString", "")),
             "build": str(info.get("CFBundleVersion", "")), "minimumSystem": str(info.get("LSMinimumSystemVersion", ""))}
    if not ID.fullmatch(facts["id"]):
        raise Rejected("CFBundleIdentifier ist ungueltig")
    for field in ("version", "build", "minimumSystem"):
        if not NUMBER.fullmatch(facts[field]):
            raise Rejected(f"{field} muss aus Zahlen und Punkten bestehen, ist aber {facts[field]!r}")
    return {**facts, "name": str(info.get("CFBundleDisplayName") or info.get("CFBundleName") or root[:-4]), "team": team,
            "architectures": sorted({name for name, _ in parts if name}), "icon": image}


# --- the repo ---------------------------------------------------------------------------------------

def write(path, data, mode=0o644):
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, name = tempfile.mkstemp(dir=path.parent)
    with os.fdopen(handle, "wb") as stream:
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())
    os.chmod(name, mode)
    os.replace(name, path)


def dump(value):
    return (json.dumps(value, indent=2, ensure_ascii=False, sort_keys=True) + "\n").encode()


class Repo:
    def __init__(self, data, keep=3, allow_unnotarized=False):
        self.data, self.keep, self.allow_unnotarized = Path(data), max(keep, 1), allow_unnotarized
        self.public, self.config_file = self.data / "public", self.data / "config.json"

    @contextlib.contextmanager
    def lock(self):
        self.data.mkdir(parents=True, exist_ok=True)
        with (self.data / ".lock").open("a") as stream:
            fcntl.flock(stream, fcntl.LOCK_EX)
            yield

    def init(self, name, description="", website=""):
        """Idempotent: an existing key or config is never replaced."""
        with self.lock():
            key = self.data / "signing.key"
            if not key.exists() and not os.environ.get("MACREPO_KEY"):
                write(key, base64.b64encode(Ed25519PrivateKey.generate().private_bytes_raw()) + b"\n", 0o600)
            if not self.config_file.exists():
                write(self.config_file, dump({"name": name, "description": description, "website": website, "apps": {}}))
        self.build()

    @property
    def key(self):
        text = os.environ.get("MACREPO_KEY")
        if not text:
            file = self.data / "signing.key"
            if not file.exists():
                raise Rejected("Kein Schluessel vorhanden, zuerst 'init' ausfuehren")
            text = file.read_text()
        return Ed25519PrivateKey.from_private_bytes(base64.b64decode(text))

    @property
    def public_key(self):
        return base64.b64encode(self.key.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)).decode()

    def app_folders(self):
        folder = self.data / "releases"
        return sorted(folder.iterdir()) if folder.exists() else []

    @staticmethod
    def releases(folder):
        rows = [json.loads(path.read_text()) for path in folder.glob("*.json")]
        return sorted(rows, key=lambda row: version_key(row["build"]), reverse=True)

    def add(self, archive, notes=""):
        archive = Path(archive)
        app = inspect(archive, self.allow_unnotarized)
        digest = hashlib.sha256()
        with archive.open("rb") as stream:
            while block := stream.read(1024**2):
                digest.update(block)
        with self.lock():
            folder = self.data / "releases" / app["id"]
            current = next(iter(self.releases(folder)), None)
            if current:
                if current["sha256"] == digest.hexdigest():
                    return app, False
                if current["team"] != app["team"]:
                    raise Rejected(f"{app['id']} gehoert bereits zum Team {current['team']}")
                if version_key(app["build"]) <= version_key(current["build"]):
                    raise Rejected(f"Build {app['build']} muss hoeher sein als {current['build']}")
                if version_key(app["version"]) < version_key(current["version"]):
                    raise Rejected(f"Version {app['version']} ist aelter als {current['version']}")
            path = f"apps/{app['id']}/{app['build']}/{app['id']}-{app['version']}.zip"
            target = self.public / path
            target.parent.mkdir(parents=True, exist_ok=True)
            partial = target.with_suffix(".partial")
            shutil.copyfile(archive, partial)
            os.replace(partial, target)
            icon = app.pop("icon")
            if icon:
                app["icon"] = f"apps/{app['id']}/icon-{hashlib.sha256(icon).hexdigest()[:12]}.png"
                write(self.public / app["icon"], icon)
            now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
            write(folder / f"{app['build']}.json", dump({**app, "url": path, "size": archive.stat().st_size,
                  "sha256": digest.hexdigest(), "date": now, "notes": notes.strip()}))
            for old in self.releases(folder)[self.keep:]:
                shutil.rmtree((self.public / old["url"]).parent, ignore_errors=True)
                (folder / f"{old['build']}.json").unlink(missing_ok=True)
            self._build()
        return app, True

    def build(self):
        with self.lock():
            self._build()

    def _build(self):
        config, apps = json.loads(self.config_file.read_text()), []
        for folder in self.app_folders():
            releases = self.releases(folder)
            if not releases:
                continue
            latest = releases[0]
            fields = ("version", "build", "url", "size", "sha256", "minimumSystem", "architectures", "date", "notes")
            entry = {"id": latest["id"], "name": latest["name"], "team": latest["team"],
                     "releases": [{field: row[field] for field in fields if row.get(field)} for row in releases]}
            if latest.get("icon"):
                entry["icon"] = latest["icon"]
            extra = config.get("apps", {}).get(latest["id"], {})
            entry.update({field: extra[field] for field in
                          ("name", "summary", "description", "category", "icon", "screenshots") if extra.get(field)})
            apps.append(entry)
        index = {"name": config["name"], "apps": apps, "sequence": max(int(time.time()), self.sequence() + 1)}
        index.update({field: config[field] for field in ("description", "website") if config.get(field)})
        text = json.dumps(index, ensure_ascii=False, sort_keys=True)
        signature = base64.b64encode(self.key.sign(CONTEXT + text.encode())).decode()
        write(self.public / "repo.json", dump({"format": 1, "key": self.public_key, "signature": signature, "index": text}))

    def sequence(self):
        try:
            return json.loads(json.loads((self.public / "repo.json").read_text())["index"])["sequence"]
        except (OSError, ValueError, KeyError):
            return 0


# --- checking a repo --------------------------------------------------------------------------------

def open_envelope(data, key=None):
    try:
        envelope = json.loads(data)
        if envelope["format"] != 1:
            raise Rejected("Unbekanntes Format")
        if key and envelope["key"] != key:
            raise Rejected("Das Repo ist mit einem anderen Schluessel signiert")
        Ed25519PublicKey.from_public_bytes(base64.b64decode(envelope["key"], validate=True)).verify(
            base64.b64decode(envelope["signature"], validate=True), CONTEXT + envelope["index"].encode())
        return envelope["key"], json.loads(envelope["index"])
    except InvalidSignature:
        raise Rejected("Die Signatur ist ungueltig") from None
    except (ValueError, KeyError, TypeError, AttributeError):
        raise Rejected("Das ist kein App-Repo") from None


def repo_url(address):
    parts = urllib.parse.urlsplit(address if "://" in address else "https://" + address)
    path = parts.path if parts.path.endswith(".json") else parts.path.rstrip("/") + "/repo.json"
    return urllib.parse.urlunsplit((parts.scheme, parts.netloc, path, "", ""))


def check(address, key=None):
    url = repo_url(address)
    if not url.startswith(("https://", "http://127.0.0.1:")):
        raise Rejected("Repos muessen ueber HTTPS erreichbar sein")
    try:
        with urllib.request.urlopen(url, timeout=20) as response:
            data = response.read(MAX_INDEX + 1)
    except OSError as error:
        raise Rejected(f"{url} ist nicht erreichbar: {error}") from None
    if len(data) > MAX_INDEX:
        raise Rejected("Der Index ist zu gross")
    return open_envelope(data, key)


# --- container --------------------------------------------------------------------------------------

def handler(repo, token):
    uploading = threading.Lock()

    class Handler(http.server.BaseHTTPRequestHandler):
        timeout = 60
        server_version, sys_version = "macrepo", ""

        def do_GET(self):
            path = urllib.parse.unquote(urllib.parse.urlsplit(self.path).path)
            if path == "/health":
                return self.answer(200, status="ok")
            root = repo.public.resolve()
            file = (root / path.lstrip("/")).resolve() if "\0" not in path else root
            if not file.is_relative_to(root) or not file.is_file() or file.suffix == ".partial":
                return self.answer(404, error="Nicht gefunden")
            with file.open("rb") as stream:
                self.send_response(200)
                self.send_header("Content-Type", mimetypes.guess_type(file.name)[0] or "application/octet-stream")
                self.send_header("Content-Length", str(os.fstat(stream.fileno()).st_size))
                self.send_header("Cache-Control", "no-cache" if file.name == "repo.json" else "public, max-age=86400")
                self.send_header("X-Content-Type-Options", "nosniff")
                self.end_headers()
                if self.command == "GET":
                    shutil.copyfileobj(stream, self.wfile, 1024**2)

        do_HEAD = do_GET

        def do_PUT(self):
            self.close_connection = True  # a refused upload leaves an unread body behind
            given = self.headers.get("Authorization", "").removeprefix("Bearer ")
            if not token or not hmac.compare_digest(given.encode(), token.encode()):
                return self.answer(401, error="Upload-Token fehlt oder ist falsch")
            if self.path != "/publish":
                return self.answer(404, error="Uploads gehen an /publish")
            length = self.headers.get("Content-Length", "")
            if not length.isdigit() or not 0 < int(length) <= MAX_ARCHIVE:
                return self.answer(413, error="Content-Length fehlt oder ist zu gross")
            if not uploading.acquire(blocking=False):
                return self.answer(409, error="Ein anderer Upload laeuft gerade")
            try:
                notes = base64.b64decode(self.headers.get("X-Notes-Base64", ""), validate=True).decode()
                with tempfile.NamedTemporaryFile(dir=repo.data, suffix=".zip") as upload:
                    remaining = int(length)
                    while remaining:
                        block = self.rfile.read(min(1024**2, remaining))
                        if not block:
                            raise Rejected("Upload ist unvollstaendig")
                        upload.write(block)
                        remaining -= len(block)
                    upload.flush()
                    app, new = repo.add(upload.name, notes)
                self.answer(200, status="published" if new else "already-published", app=app["id"],
                            version=app["version"], build=app["build"])
            except Rejected as error:
                self.answer(422, error=str(error))
            except ValueError:
                self.answer(422, error="X-Notes-Base64 ist nicht lesbar")
            finally:
                uploading.release()

        def answer(self, code, **body):
            data = json.dumps(body, ensure_ascii=False).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(data)

    return Handler


def secret(name):
    file = os.environ.get(name + "_FILE")
    return Path(file).read_text().strip() if file else os.environ.get(name, "")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--data", default=os.environ.get("MACREPO_DATA", "data"))
    parser.add_argument("--keep", type=int, default=int(os.environ.get("MACREPO_KEEP", "3")), help="Versionen je App")
    commands = parser.add_subparsers(dest="command", required=True)
    command = commands.add_parser("init")
    command.add_argument("--name", required=True)
    command.add_argument("--description", default="")
    command.add_argument("--website", default="")
    command = commands.add_parser("add")
    command.add_argument("archive")
    command.add_argument("--notes", default="")
    commands.add_parser("build")
    command = commands.add_parser("serve")
    command.add_argument("--port", type=int, default=8080)
    command.add_argument("--host", default="0.0.0.0")
    command = commands.add_parser("address")
    command.add_argument("url")
    command = commands.add_parser("check")
    command.add_argument("url")
    command.add_argument("--key")
    options = parser.parse_args()
    repo = Repo(options.data, options.keep, os.environ.get("MACREPO_ALLOW_UNNOTARIZED") == "1")
    try:
        if options.command == "init":
            repo.init(options.name, options.description, options.website)
            print("Oeffentlicher Schluessel:", repo.public_key)
        elif options.command == "add":
            app, new = repo.add(options.archive, options.notes)
            print(app["name"], app["version"], "veroeffentlicht" if new else "war schon veroeffentlicht")
        elif options.command == "build":
            repo.build()
        elif options.command == "address":
            key = repo.public_key.rstrip("=").replace("+", "-").replace("/", "_")
            print(repo_url(options.url).removesuffix("/repo.json") + "#key=" + key)
        elif options.command == "check":
            key, index = check(options.url, options.key)
            print(f"Gueltig: {index['name']}, {len(index['apps'])} Apps, Schluessel {key}")
        elif options.command == "serve":
            repo.init(os.environ.get("REPO_NAME", "App-Repo"), os.environ.get("REPO_DESCRIPTION", ""),
                      os.environ.get("REPO_WEBSITE", ""))
            token = secret("REPO_UPLOAD_TOKEN")
            print("Schluessel:", repo.public_key, "| Uploads:", "an" if token else "aus (REPO_UPLOAD_TOKEN fehlt)", flush=True)
            http.server.ThreadingHTTPServer((options.host, options.port), handler(repo, token)).serve_forever()
    except Rejected as error:
        sys.exit(f"Fehler: {error}")


if __name__ == "__main__":
    main()
