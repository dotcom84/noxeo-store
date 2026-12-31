#!/bin/bash
# Builds, signs, notarizes and publishes noxeo Store as a GitHub release. Run it on the Mac that holds the
# "Developer ID Application" certificate. The version comes from Support/Info.plist, the notes from CHANGELOG.md.
# Installed stores read update.json to update themselves.
#
#   scripts/release.sh             # tag v<version> and a public release with ZIP and checksum
#   scripts/release.sh --dry-run   # only build and pack, ad hoc signed; publishes nothing
#
# SIGN_IDENTITY   default "Developer ID Application" (needed in full if there are several)
# NOTARY_PROFILE  keychain profile, created once with: xcrun notarytool store-credentials <profile>
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "Fehler: $*" >&2; exit 1; }
dry=0
case "${1:-}" in
  --dry-run) dry=1 ;;
  "") ;;
  *) fail "Unbekannte Option: $1" ;;
esac
version="$(plutil -extract CFBundleShortVersionString raw Support/Info.plist)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Version $version hat nicht die Form 1.2.3"
tag="v$version"
commit="$(git rev-parse HEAD)"
notes="$(awk -v head="## $version" '$0 == head {on=1; next} /^## / {on=0} on' CHANGELOG.md)"
[[ -n "${notes//[[:space:]]/}" ]] || fail "In CHANGELOG.md fehlt der Abschnitt \"## $version\""

if ((dry)); then
  identity=-
else
  identity="${SIGN_IDENTITY:-Developer ID Application}"
  : "${NOTARY_PROFILE:?Name des notarytool-Profils im Schluesselbund angeben}"
  # No pipes into grep -q: it stops reading at the first match, which pipefail reports as a failure.
  identities="$(security find-identity -v -p codesigning)"
  grep -qF "$identity" <<<"$identities" || fail "Kein Zertifikat \"$identity\" im Schlüsselbund"
  [[ -z "$(git status --porcelain)" ]] || fail "Es gibt offene Änderungen"
  git fetch -q origin main
  [[ "$commit" == "$(git rev-parse origin/main)" ]] || fail "HEAD ist nicht der Stand von origin/main"
  [[ -z "$(git ls-remote --tags origin "refs/tags/$tag")" ]] || fail "$tag gibt es schon, zuerst die Version erhöhen"
  state="$(gh run list --workflow check.yml --commit "$commit" --limit 1 --json conclusion --jq '.[0].conclusion')"
  [[ "$state" == success ]] || fail "Die Prüfung auf GitHub ist für diesen Commit nicht grün"
fi

SIGN_IDENTITY="$identity" scripts/build-app.sh
app="dist/noxeo Store.app"
zip="dist/noxeo-Store-$version.zip"
pack() { rm -f "$zip"; ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"; }
pack
if ((!dry)); then
  signature="$(codesign -dvv "$app" 2>&1)"
  grep -q "^Authority=Developer ID Application" <<<"$signature" || fail "Nicht mit Developer ID signiert"
  answer="$(xcrun notarytool submit "$zip" --keychain-profile "$NOTARY_PROFILE" --wait --timeout 30m --output-format json)"
  [[ "$(plutil -extract status raw -o - - <<<"$answer")" == Accepted ]] || fail "Notarisierung abgelehnt: $answer"
  xcrun stapler staple "$app"
  spctl --assess --type execute "$app"
  pack   # again, now with the notarization ticket inside
fi
(cd dist && shasum -a 256 "$(basename "$zip")" | tee "$(basename "$zip").sha256")
team="$(codesign -dvv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if ((dry)); then team=DRYRUN0000; fi
python3 scripts/update-info.py "$app" "$zip" \
  "https://github.com/dotcom84/noxeo-store/releases/download/$tag/$(basename "$zip")" "$team" "$notes" > dist/update.json
if ((dry)); then echo "Probelauf, nichts veröffentlicht: $zip"; exit; fi
gh release create "$tag" "$zip" "$zip.sha256" dist/update.json --target "$commit" --title "noxeo Store $version" --notes "$notes"
