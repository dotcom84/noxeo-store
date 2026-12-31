#!/bin/bash
# End-to-end test: builds a test app in two versions, serves them with macrepo.py and installs/updates it for real.
# Needs an "Apple Development" certificate. E2E_FOLDER: install location (default: a temporary folder).
# E2E_NOTARIZED_APP: optional path of any notarized app, to check the notarization rule (read only).
set -euo pipefail
cd "$(dirname "$0")/.."
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ && !found {print $2; found=1}')}"
: "${identity:?no Apple Development certificate}"
work="$(mktemp -d)"
export E2E_FOLDER="${E2E_FOLDER:-$work/Applications}"
mkdir -p "$E2E_FOLDER"
if [[ -e "$E2E_FOLDER/Store Testapp.app" ]]; then echo "$E2E_FOLDER/Store Testapp.app exists already" >&2; exit 1; fi
server=""
cleanup() {
  if [[ -n "$server" ]]; then kill "$server"; fi
  rm -rf "${E2E_FOLDER:?}/Store Testapp.app"
  rm -rf "${work:?}"
}
trap cleanup EXIT

# Quits on its own after a few seconds, so the waiting update can go through.
cat > "$work/main.swift" <<'S'
import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
DispatchQueue.main.asyncAfter(deadline: .now() + 6) { exit(0) }
app.run()
S
swiftc "$work/main.swift" -o "$work/run"
export MACREPO_ALLOW_UNNOTARIZED=1
for version in 1 2; do
  app="$work/build$version/Store Testapp.app"
  mkdir -p "$app/Contents/MacOS"
  cp "$work/run" "$app/Contents/MacOS/run"
  plutil -create xml1 "$app/Contents/Info.plist"
  for pair in "CFBundleIdentifier=me.stiffel.noxeo.store.testapp" "CFBundleName=Store Testapp" "CFBundleExecutable=run" \
              "CFBundlePackageType=APPL" "CFBundleShortVersionString=$version.0" "CFBundleVersion=$version" "LSMinimumSystemVersion=14.0"; do
    plutil -insert "${pair%%=*}" -string "${pair#*=}" "$app/Contents/Info.plist"
  done
  codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
  ditto -c -k --keepParent "$app" "$work/$version.zip"
  python3 repo/macrepo.py --data "$work/data$version" init --name "Test $version" > /dev/null
  python3 repo/macrepo.py --data "$work/data$version" add "$work/$version.zip"
done
mkdir "$work/public"
cp -R "$work/data1/public" "$work/public/v1"
cp -R "$work/data2/public" "$work/public/v2"
cp -R "$work/data2/public" "$work/public/tampered"
python3 - "$work"/public/tampered/apps/*/*/*.zip <<'P'
import sys
with open(sys.argv[1], "r+b") as f:
    f.seek(200); byte = f.read(1); f.seek(200); f.write(bytes([byte[0] ^ 1]))
P
port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
python3 -m http.server "$port" --bind 127.0.0.1 --directory "$work/public" > /dev/null 2>&1 &
server=$!
for _ in $(seq 50); do curl -sf "http://127.0.0.1:$port/v1/repo.json" > /dev/null && break; sleep 0.1; done
E2E_URL="http://127.0.0.1:$port" swift test --filter EndToEnd
