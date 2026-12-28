#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "Usage: bash .github/scripts/bundle-app.sh BUILD_DIR OUTPUT_APP [MLX_METALLIB]" >&2
  exit 2
fi
build_dir="$1"
output_app="$2"
if [ -e "$output_app" ]; then
  echo "Output already exists: $output_app" >&2
  exit 1
fi
for resource in SwiftTranslate SwiftTranslate_SwiftTranslate.bundle KeyboardShortcuts_KeyboardShortcuts.bundle Sparkle.framework; do
  if [ ! -e "$build_dir/$resource" ]; then
    echo "Required build output is missing: $build_dir/$resource" >&2
    exit 1
  fi
done

mkdir -p "$output_app/Contents/MacOS" "$output_app/Contents/Resources" "$output_app/Contents/Frameworks"
cp "$build_dir/SwiftTranslate" "$output_app/Contents/MacOS/SwiftTranslate"
cp -R "$build_dir/SwiftTranslate_SwiftTranslate.bundle" "$output_app/Contents/Resources/"
cp -R "$build_dir/KeyboardShortcuts_KeyboardShortcuts.bundle" "$output_app/Contents/Resources/"
ditto "$build_dir/Sparkle.framework" "$output_app/Contents/Frameworks/Sparkle.framework"
# Gemma needs these: the tokenizer's resources and the Metal library of MLX.
for bundle in "$build_dir"/swift-transformers_*.bundle "$build_dir"/swift-crypto_*.bundle; do
  if [ -e "$bundle" ]; then cp -R "$bundle" "$output_app/Contents/Resources/"; fi
done
if [ "$#" -eq 3 ]; then
  mkdir -p "$output_app/Contents/Resources/mlx-swift_Cmlx.bundle"
  cp "$3" "$output_app/Contents/Resources/mlx-swift_Cmlx.bundle/default.metallib"
fi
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
# Some packages ship read-only files, and Sparkle cannot clear the quarantine flag of those.
chmod -R u+w "$output_app"
printf 'App bundle: %s\n' "$output_app"
