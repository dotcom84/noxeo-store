import base64
import http.server
import io
import json
from pathlib import Path
import plistlib
import struct
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import macrepo  # noqa: E402


def macho(team="ABCDE12345"):
    """Smallest signed-looking arm64 Mach-O: header, LC_CODE_SIGNATURE, code directory."""
    name = team.encode() + b"\0" if team else b""
    directory = struct.pack(">12I", 0xFADE0C02, 52 + len(name), 0x20500, 0x10000, 0, 0, 0, 0, 0, 0, 0, 0)
    directory += struct.pack(">I", 52 if team else 0) + name
    blob = struct.pack(">5I", 0xFADE0CC0, 20 + len(directory), 1, 0, 20) + directory
    return struct.pack("<8I", 0xFEEDFACF, 0x0100000C, 0, 2, 1, 16, 0, 0) + struct.pack("<4I", 0x1D, 16, 48, len(blob)) + blob


def app(folder, version="1.0.0", build="1", team="ABCDE12345", stapled=True, bundle="org.example.app", extra=None):
    path = Path(folder) / f"{bundle}-{build}-{team}.zip"
    info = {"CFBundleIdentifier": bundle, "CFBundleName": "Beispiel", "CFBundleExecutable": "run",
            "CFBundleShortVersionString": version, "CFBundleVersion": build, "LSMinimumSystemVersion": "14.0",
            "CFBundleIconFile": "AppIcon"}
    png = b"\x89PNG\r\n\x1a\nicon"
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("Beispiel.app/Contents/Info.plist", plistlib.dumps(info))
        archive.writestr("Beispiel.app/Contents/MacOS/run", macho(team))
        archive.writestr("Beispiel.app/Contents/Resources/AppIcon.icns",
                         struct.pack(">4sI4sI", b"icns", 16 + len(png), b"ic08", 8 + len(png)) + png)
        if stapled:
            archive.writestr("Beispiel.app/Contents/CodeResources", b"ticket")
        for name in extra or []:
            archive.writestr(name, b"x")
    return path


class RepoTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.repo = macrepo.Repo(self.folder / "data", keep=2)
        self.repo.init("Test")

    def index(self):
        return macrepo.open_envelope((self.repo.public / "repo.json").read_bytes(), self.repo.public_key)[1]

    def test_publish(self):
        self.assertTrue(self.repo.add(app(self.folder), "Neu")[1])
        entry = self.index()["apps"][0]
        self.assertEqual((entry["id"], entry["team"], entry["releases"][0]["architectures"]),
                         ("org.example.app", "ABCDE12345", ["arm64"]))
        self.assertTrue((self.repo.public / entry["icon"]).exists())
        self.assertTrue((self.repo.public / entry["releases"][0]["url"]).exists())
        self.assertFalse(self.repo.add(app(self.folder))[1], "dasselbe Archiv ist folgenlos")

    def test_refusals(self):
        self.repo.add(app(self.folder, "2.0", "5"))
        for bad in (app(self.folder, "2.1", "4"), app(self.folder, "1.0", "6"), app(self.folder, "3.0", "7", team="ZZZZZ99999"),
                    app(self.folder, "3.0", "8", stapled=False), app(self.folder, "3.0", "9", team=""),
                    app(self.folder, "x", "10"), app(self.folder, "3.0", "11", extra=["Zweite.app/x"])):
            with self.assertRaises(macrepo.Rejected, msg=bad.name):
                self.repo.add(bad)
        self.assertEqual(len(self.index()["apps"][0]["releases"]), 1)

    def test_prune_sequence_and_key(self):
        key, last = self.repo.public_key, self.index()["sequence"]
        for build in ("1", "2", "3"):
            self.repo.add(app(self.folder, "1." + build, build))
            self.assertGreater(self.index()["sequence"], last)
            last = self.index()["sequence"]
        self.assertEqual([r["build"] for r in self.index()["apps"][0]["releases"]], ["3", "2"])
        self.assertFalse((self.repo.public / "apps/org.example.app/1").exists())
        self.repo.init("Anders")
        self.assertEqual((self.repo.public_key, self.index()["name"]), (key, "Test"))

    def test_tampering(self):
        envelope = json.loads((self.repo.public / "repo.json").read_text())
        envelope["index"] = envelope["index"].replace("Test", "Fake")
        with self.assertRaises(macrepo.Rejected):
            macrepo.open_envelope(json.dumps(envelope))
        with self.assertRaises(macrepo.Rejected):
            macrepo.open_envelope((self.repo.public / "repo.json").read_bytes(), base64.b64encode(b"0" * 32).decode())

    def test_server(self):
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), macrepo.handler(self.repo, "geheim"))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        base = f"http://127.0.0.1:{server.server_port}"

        def put(token, data=app(self.folder).read_bytes()):
            headers = {"Authorization": "Bearer " + token, "X-Notes-Base64": base64.b64encode("Größer".encode()).decode()}
            request = urllib.request.Request(base + "/publish", io.BytesIO(data), {**headers, "Content-Length": str(len(data))}, method="PUT")
            with urllib.request.urlopen(request) as response:
                return json.load(response)["status"]

        for token, data, code in (("falsch", b"x", 401), ("geheim", b"kein zip", 422)):
            with self.assertRaises(urllib.error.HTTPError) as caught:
                put(token, data)
            self.assertEqual(caught.exception.code, code)
            caught.exception.close()
        self.assertEqual((put("geheim"), put("geheim")), ("published", "already-published"))
        self.assertEqual(macrepo.check(base)[1]["apps"][0]["releases"][0]["notes"], "Größer")
        for path in ("/../signing.key", "/%2e%2e/signing.key", "/..%2fconfig.json", "/"):
            with self.assertRaises(urllib.error.HTTPError) as caught:
                urllib.request.urlopen(base + path)
            self.assertEqual(caught.exception.code, 404)
            caught.exception.close()

    def test_address(self):
        for text in ("example.org/apps", "https://example.org/apps/", "https://example.org/apps/repo.json#key=x"):
            self.assertEqual(macrepo.repo_url(text), "https://example.org/apps/repo.json")


if __name__ == "__main__":
    unittest.main()
