#!/usr/bin/env bash
# Builds the local test app "Platon Translate" (Apple silicon only, ad-hoc signed).
set -euo pipefail
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "Usage: bash .github/scripts/bundle-prototype.sh OUTPUT_DIR [MLX_METALLIB]" >&2
  exit 2
fi
# BETA=1 builds "Platon Translate Beta": an app of its own next to the installed one, with its own settings.
name="Platon Translate"
identifier=com.philippbev.SwiftTranslate.Prototype
if [ -n "${BETA:-}" ]; then
  name="Platon Translate Beta"
  identifier=com.philippbev.SwiftTranslate.Beta
fi
app="$1/$name.app"
# mlx-swift 0.33.1 contains MLX 0.32.5. Its Metal library must have exactly this version.
# Compiling it needs Xcode's Metal toolchain; LM Studio ships the same library prebuilt.
mlx_version=0.32.5
metallib="${2:-}"
if [ -z "$metallib" ]; then
  for info in "$HOME"/.lmstudio/extensions/backends/vendor/_amphibian/app-mlx-generate-mac26-arm64@*/lib/python*/site-packages/mlx_metal-"$mlx_version".dist-info; do
    candidate="$(dirname "$info")/mlx/lib/mlx.metallib"
    if [ -f "$candidate" ]; then metallib="$candidate"; fi
  done
fi
[ -f "$metallib" ] || { echo "No MLX $mlx_version Metal library found; pass its path." >&2; exit 1; }

# The default build system would compile the Metal shaders itself.
swift build -c release --build-system native
build_dir=$(swift build -c release --build-system native --show-bin-path)
bash .github/scripts/bundle-app.sh "$build_dir" "$app" "$metallib"
info="$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $identifier" "$info"
/usr/libexec/PlistBuddy -c "Set :CFBundleName $name" -c "Set :CFBundleDisplayName $name" "$info"
# The prototype must not replace itself with the released app.
/usr/libexec/PlistBuddy -c "Delete :SUFeedURL" "$info"
SIGNING_IDENTITY=- bash .github/scripts/sign-app.sh "$app"
codesign --verify --deep --strict "$app"
printf 'Prototype: %s\n' "$app"
