"""update.json for a release: update-info.py <app> <zip> <download url> <team id> <notes>"""
import datetime
import hashlib
import json
import pathlib
import plistlib
import subprocess
import sys

app, archive, url, team, notes = sys.argv[1:]
info = plistlib.loads(pathlib.Path(app, "Contents/Info.plist").read_bytes())
data = pathlib.Path(archive).read_bytes()
binary = pathlib.Path(app, "Contents/MacOS", info["CFBundleExecutable"])
architectures = subprocess.run(["lipo", "-archs", binary], capture_output=True, text=True, check=True).stdout.split()
print(json.dumps({
    "id": info["CFBundleIdentifier"], "name": info["CFBundleName"], "team": team,
    "summary": "App-Store für macOS mit offenen Repos",
    "releases": [{
        "version": info["CFBundleShortVersionString"], "build": info["CFBundleVersion"], "url": url, "size": len(data),
        "sha256": hashlib.sha256(data).hexdigest(), "minimumSystem": info["LSMinimumSystemVersion"],
        "architectures": sorted(architectures), "notes": notes.strip(),
        "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}]}, ensure_ascii=False, indent=2))
