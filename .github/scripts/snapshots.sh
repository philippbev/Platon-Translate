#!/usr/bin/env bash
# Takes pictures of the app's windows with invented texts, without focus, input or access to real settings.
set -euo pipefail
output="$(mkdir -p "${1:-dist/screenshots/v2}" && cd "${1:-dist/screenshots/v2}" && pwd)"
export SNAPSHOTS=1
build=(--build-system native --scratch-path .build/snapshots)
swift build "${build[@]}"
app=.build/snapshots/SwiftTranslateSnapshots.app
rm -rf "$app"
bash .github/scripts/bundle-app.sh "$(swift build "${build[@]}" --show-bin-path)" "$app"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.philippbev.SwiftTranslate.Snapshots.Prototype" \
  -c "Set :CFBundleName SwiftTranslate Prototyp" "$app/Contents/Info.plist"
codesign --force --sign - "$app"
SNAPSHOT_DIR="$output" "$app/Contents/MacOS/SwiftTranslate" -AppleLanguages "(de)"
