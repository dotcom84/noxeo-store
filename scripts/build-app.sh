#!/bin/bash
# Builds dist/noxeo Store.app. SIGN_IDENTITY: "Developer ID Application: …" for releases, default ad hoc.
# CONFIGURATION=debug allows local test repos (http://127.0.0.1).
# For tests next to an installed store: BUNDLE_ID (own settings and permissions), APP_NAME, VERSION, BUILD, UPDATE_URL.
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${CONFIGURATION:-release}"
identity="${SIGN_IDENTITY:--}"
swift build -c "$configuration" --product NoxeoStore
id="${BUNDLE_ID:-me.stiffel.noxeo.store}"
name="${APP_NAME:-noxeo Store}"
app="dist/$name.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Library/LaunchAgents"
cp "$(swift build -c "$configuration" --show-bin-path)/NoxeoStore" "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
cp Support/AppIcon.icns "$app/Contents/Resources/"
for agent in background check; do  # "check" is only there so that BackgroundCheck.migrate can sign it off
  sed "s/me\.stiffel\.noxeo\.store/$id/g" "Support/me.stiffel.noxeo.store.$agent.plist" > "$app/Contents/Library/LaunchAgents/$id.$agent.plist"
done
cp directory/repos.json "$app/Contents/Resources/"
set_info() { if [[ -n "$2" ]]; then plutil -replace "$1" -string "$2" "$app/Contents/Info.plist"; fi; }
set_info CFBundleIdentifier "$id"
set_info CFBundleName "$name"
set_info CFBundleDisplayName "$name"
set_info CFBundleShortVersionString "${VERSION:-}"
set_info CFBundleVersion "${BUILD:-}"
set_info StoreDirectoryURL "${DIRECTORY_URL:-}"
set_info StoreUpdateURL "${UPDATE_URL:-}"
options=(--force --options runtime --sign "$identity")
if [[ "$identity" != - ]]; then options+=(--timestamp); fi
codesign "${options[@]}" "$app"
codesign --verify --strict "$app"
echo "$app"
