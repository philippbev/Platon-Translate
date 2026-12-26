#!/usr/bin/env bash
# Builds the local test app "SwiftTranslate Prototyp" (Apple silicon only, ad-hoc signed).
set -euo pipefail
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "Usage: bash .github/scripts/bundle-prototype.sh OUTPUT_DIR [MLX_METALLIB]" >&2
  exit 2
fi
app="$1/SwiftTranslate Prototyp.app"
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
bash .github/scripts/bundle-app.sh "$build_dir" "$app"
for bundle in "$build_dir"/swift-transformers_*.bundle "$build_dir"/swift-crypto_*.bundle; do
  if [ -e "$bundle" ]; then cp -R "$bundle" "$app/Contents/Resources/"; fi
done
mkdir -p "$app/Contents/Resources/mlx-swift_Cmlx.bundle"
cp "$metallib" "$app/Contents/Resources/mlx-swift_Cmlx.bundle/default.metallib"
info="$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.philippbev.SwiftTranslate.Prototype" \
  -c "Set :CFBundleName SwiftTranslate Prototyp" -c "Set :CFBundleDisplayName SwiftTranslate Prototyp" "$info"
codesign --deep --force --sign - --entitlements SwiftTranslate/Support/SwiftTranslate.entitlements "$app"
codesign --verify --deep --strict "$app"
printf 'Prototype: %s\n' "$app"
