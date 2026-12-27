#!/usr/bin/env bash
# Has Apple notarize a signed app and attaches the result to it.
# Needs NOTARY_KEY_PATH, NOTARY_KEY_ID and NOTARY_ISSUER_ID.
set -euo pipefail
if [ "$#" -ne 2 ]; then
  echo "Usage: bash .github/scripts/notarize-app.sh APP ZIP" >&2
  exit 2
fi
app="$1"
zip="$2"
credentials=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")

ditto -c -k --keepParent "$app" "$zip"
id=$(xcrun notarytool submit "$zip" "${credentials[@]}" --output-format json | plutil -extract id raw -o - -)
echo "Submitted to Apple: $id"

# "notarytool submit --wait" gives up when the connection drops once, and Apple can take hours.
deadline=$((SECONDS + ${NOTARY_TIMEOUT:-16200}))
status=""
while [ "$SECONDS" -lt "$deadline" ]; do
  if answer=$(xcrun notarytool info "$id" "${credentials[@]}" --output-format json) \
    && status=$(plutil -extract status raw -o - - <<< "$answer"); then
    echo "$(date -u +%H:%M:%S) $status"
    if [ "$status" != "In Progress" ]; then break; fi
  else
    status=""
    echo "Apple could not be reached, trying again."
  fi
  sleep "${NOTARY_INTERVAL:-60}"
done

if [ "$status" != "Accepted" ]; then
  echo "The app is not notarized. Last status: ${status:-unknown}" >&2
  xcrun notarytool log "$id" "${credentials[@]}" >&2 || true
  exit 1
fi
xcrun stapler staple "$app"
spctl --assess --type execute --verbose "$app"
