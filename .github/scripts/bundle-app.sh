#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "Usage: bash .github/scripts/bundle-app.sh BUILD_DIR OUTPUT_APP" >&2
  exit 2
fi
build_dir="$1"
output_app="$2"
if [ -e "$output_app" ]; then
  echo "Output already exists: $output_app" >&2
  exit 1
fi
for resource in SwiftTranslate SwiftTranslate_SwiftTranslate.bundle KeyboardShortcuts_KeyboardShortcuts.bundle; do
  if [ ! -e "$build_dir/$resource" ]; then
    echo "Required build output is missing: $build_dir/$resource" >&2
    exit 1
  fi
done

mkdir -p "$output_app/Contents/MacOS" "$output_app/Contents/Resources"
cp "$build_dir/SwiftTranslate" "$output_app/Contents/MacOS/SwiftTranslate"
cp -R "$build_dir/SwiftTranslate_SwiftTranslate.bundle" "$output_app/Contents/Resources/"
cp -R "$build_dir/KeyboardShortcuts_KeyboardShortcuts.bundle" "$output_app/Contents/Resources/"
cp SwiftTranslate/Resources/AppIcon.icns "$output_app/Contents/Resources/"
# The accent color for the system's own controls
xcrun actool SwiftTranslate/Support/Assets.xcassets --compile "$output_app/Contents/Resources" --platform macosx \
  --minimum-deployment-target 26.0 --accent-color AccentColor --output-partial-info-plist /dev/null >/dev/null
cp SwiftTranslate/Support/Info.plist "$output_app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$output_app/Contents/Info.plist"
if printenv SWIFTTRANSLATE_BUILD_NUMBER >/dev/null; then
  if [[ ! "$SWIFTTRANSLATE_BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
    echo "SWIFTTRANSLATE_BUILD_NUMBER must be numeric." >&2
    exit 1
  fi
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $SWIFTTRANSLATE_BUILD_NUMBER" "$output_app/Contents/Info.plist"
fi
printf 'App bundle: %s\n' "$output_app"
