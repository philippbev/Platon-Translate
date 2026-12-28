#!/usr/bin/env bash
# Signs the app from the inside out, as Sparkle requires (never with --deep).
# SIGNING_IDENTITY names a Developer ID certificate. Without it, the signature is ad hoc.
set -euo pipefail
if [ "$#" -ne 1 ]; then
  echo "Usage: bash .github/scripts/sign-app.sh APP" >&2
  exit 2
fi
app="$1"
identity="${SIGNING_IDENTITY:--}"
options=(--force --sign "$identity")
# Notarization needs both. An ad-hoc app with the hardened runtime could not load Sparkle.
if [ "$identity" != - ]; then options+=(--options runtime --timestamp); fi

sparkle="$app/Contents/Frameworks/Sparkle.framework"
codesign "${options[@]}" "$sparkle/Versions/B/XPCServices/Installer.xpc"
codesign "${options[@]}" --preserve-metadata=entitlements "$sparkle/Versions/B/XPCServices/Downloader.xpc"
codesign "${options[@]}" "$sparkle/Versions/B/Autoupdate"
codesign "${options[@]}" "$sparkle/Versions/B/Updater.app"
codesign "${options[@]}" "$sparkle"
codesign "${options[@]}" --entitlements SwiftTranslate/Support/SwiftTranslate.entitlements "$app"
