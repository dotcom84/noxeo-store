#!/bin/bash
# Builds dist/noxeo Store.app. SIGN_IDENTITY: "Developer ID Application: …" for releases, default ad hoc.
# CONFIGURATION=debug allows local test repos (http://127.0.0.1).
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${CONFIGURATION:-release}"
identity="${SIGN_IDENTITY:--}"
swift build -c "$configuration" --product NoxeoStore
app="dist/noxeo Store.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Library/LaunchAgents"
cp "$(swift build -c "$configuration" --show-bin-path)/NoxeoStore" "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
cp Support/me.stiffel.noxeo.store.check.plist "$app/Contents/Library/LaunchAgents/"
cp directory/repos.json "$app/Contents/Resources/"
if [[ -n "${DIRECTORY_URL:-}" ]]; then plutil -replace StoreDirectoryURL -string "$DIRECTORY_URL" "$app/Contents/Info.plist"; fi
options=(--force --options runtime --sign "$identity")
if [[ "$identity" != - ]]; then options+=(--timestamp); fi
codesign "${options[@]}" "$app"
codesign --verify --strict "$app"
echo "$app"
