#!/usr/bin/env bash
set -euo pipefail
if [ "$#" -ne 1 ]; then
  echo "Usage: bash .github/scripts/verify-app.sh APP" >&2
  exit 2
fi
app_path="$1"
info="$app_path/Contents/Info.plist"
plutil -lint "$info"
for key in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion; do
  actual=$(plutil -extract "$key" raw "$info")
  expected=$(plutil -extract "$key" raw SwiftTranslate/Support/Info.plist)
  if [ "$key" = CFBundleVersion ]; then
    [[ "$actual" =~ ^[0-9]+$ ]] || { echo "Invalid bundle build number." >&2; exit 1; }
  elif [ "$actual" != "$expected" ]; then
    echo "Unexpected $key: $actual; expected $expected" >&2
    exit 1
  fi
done
for bundle in SwiftTranslate_SwiftTranslate KeyboardShortcuts_KeyboardShortcuts; do
  [ -d "$app_path/Contents/Resources/$bundle.bundle" ] || { echo "Missing $bundle" >&2; exit 1; }
done
for locale in en de; do
  resource="$app_path/Contents/Resources/SwiftTranslate_SwiftTranslate.bundle"
  if [ -f "$resource/Contents/Resources/$locale.lproj/Localizable.strings" ]; then
    plutil -lint "$resource/Contents/Resources/$locale.lproj/Localizable.strings"
  else
    plutil -lint "$resource/$locale.lproj/Localizable.strings"
  fi
done
[ -f "$app_path/Contents/Resources/AppIcon.icns" ]
[ -d "$app_path/Contents/Frameworks/Sparkle.framework" ] || { echo "Missing Sparkle" >&2; exit 1; }
# Without these, the app starts but Gemma cannot run.
[ -f "$app_path/Contents/Resources/mlx-swift_Cmlx.bundle/default.metallib" ] || { echo "Missing MLX Metal library" >&2; exit 1; }
[ -d "$app_path/Contents/Resources/swift-transformers_Hub.bundle" ] || { echo "Missing tokenizer resources" >&2; exit 1; }
archs=$(lipo -archs "$app_path/Contents/MacOS/SwiftTranslate")
[ "$archs" = arm64 ] || { echo "Unexpected architectures: $archs" >&2; exit 1; }
minimum=$(plutil -extract LSMinimumSystemVersion raw "$info")
build_info=$(xcrun vtool -show-build "$app_path/Contents/MacOS/SwiftTranslate")
printf '%s\n' "$build_info" | awk -v expected="$minimum" '
  $1 == "minos" { found++; if ($2 != expected) invalid=1 }
  END { exit (!found || invalid) }
' || { echo "Executable deployment target does not match Info.plist." >&2; exit 1; }
codesign --verify --deep --strict --all-architectures --verbose=2 "$app_path"
printf 'Verified app: %s\n' "$app_path"
