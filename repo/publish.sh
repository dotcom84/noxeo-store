#!/bin/bash
# Upload a notarized app from CI: REPO_URL, REPO_UPLOAD_TOKEN; publish.sh App.zip [notes.md]
set -euo pipefail
: "${REPO_URL:?}" "${REPO_UPLOAD_TOKEN:?}"
notes=""
if [[ -n "${2:-}" ]]; then notes="$(base64 < "$2" | tr -d '\n')"; fi
# The token goes through stdin, so it does not show up in the process list.
printf 'header = "Authorization: Bearer %s"\n' "$REPO_UPLOAD_TOKEN" |
  curl --config - --silent --show-error --fail-with-body --upload-file "$1" \
    --header "X-Notes-Base64: $notes" "${REPO_URL%/}/publish"
echo
