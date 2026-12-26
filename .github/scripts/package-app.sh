#!/usr/bin/env bash
set -euo pipefail
if [ "$#" -ne 1 ]; then
  echo "Usage: bash .github/scripts/package-app.sh OUTPUT_DIR" >&2
  exit 2
fi
output_dir="$1"
if [ -e "$output_dir" ]; then
  echo "Output already exists: $output_dir" >&2
  exit 1
fi
# Building both architectures in one call would compile MLX's Metal shaders, and that build cannot
# find the separately installed Metal toolchain. Like bundle-prototype.sh, build natively instead.
# The package therefore has no MLX Metal library yet: Gemma does not run in it, only Apple's translation.
mkdir -p "$output_dir/universal"
for arch in arm64 x86_64; do
  swift build -c release --build-system native --arch "$arch"
done
arm_dir=$(swift build -c release --build-system native --arch arm64 --show-bin-path)
intel_dir=$(swift build -c release --build-system native --arch x86_64 --show-bin-path)
build_dir="$output_dir/universal"
lipo -create "$arm_dir/SwiftTranslate" "$intel_dir/SwiftTranslate" -output "$build_dir/SwiftTranslate"
cp -R "$arm_dir/SwiftTranslate_SwiftTranslate.bundle" "$arm_dir/KeyboardShortcuts_KeyboardShortcuts.bundle" "$build_dir/"
bash .github/scripts/bundle-app.sh "$build_dir" "$output_dir/SwiftTranslate.app"
codesign --deep --force --sign - --entitlements SwiftTranslate/Support/SwiftTranslate.entitlements "$output_dir/SwiftTranslate.app"
bash .github/scripts/verify-app.sh "$output_dir/SwiftTranslate.app" --universal
mkdir "$output_dir/staging"
cp -R "$output_dir/SwiftTranslate.app" "$output_dir/staging/"
ln -s /Applications "$output_dir/staging/Applications"
hdiutil create -volname SwiftTranslate -srcfolder "$output_dir/staging" -format UDZO "$output_dir/SwiftTranslate.dmg"
hdiutil verify "$output_dir/SwiftTranslate.dmg"
shasum -a 256 "$output_dir/SwiftTranslate.dmg" > "$output_dir/SHA256.txt"
printf 'Install candidate: %s\n' "$output_dir/SwiftTranslate.dmg"
