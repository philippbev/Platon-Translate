#!/usr/bin/env bash
# Builds the app for distribution (Apple silicon only) and packs it into a DMG.
# Without further settings, the signature is ad hoc. A release sets all of these:
#   SIGNING_IDENTITY                               Developer ID certificate in the keychain
#   NOTARY_KEY_PATH NOTARY_KEY_ID NOTARY_ISSUER_ID App Store Connect key for the notarization
#   SPARKLE_PRIVATE_KEY                            signs the update and writes appcast.xml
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
mkdir -p "$output_dir/staging" "$output_dir/mlx"

# mlx-swift 0.33.1 contains MLX 0.32.5. Its Metal library must have exactly this version.
# The MLX project publishes it prebuilt in its Python package, so no Metal toolchain is needed.
wheel="$output_dir/mlx/mlx_metal.whl"
curl -fsSL --retry 3 -o "$wheel" \
  https://files.pythonhosted.org/packages/e7/a3/d8420d6f61fb704fd14be453eb1993baa01310155783c128739db3d7acd7/mlx_metal-0.32.5-py3-none-macosx_26_0_arm64.whl
echo "b63657c86bcdce634536717b2415464da7b944ef09134cb96e90b3dc8ad043eb  $wheel" | shasum -a 256 -c -
unzip -q "$wheel" -d "$output_dir/mlx"

app="$output_dir/staging/Platon Translate.app"
swift build -c release --build-system native --arch arm64
build_dir=$(swift build -c release --build-system native --arch arm64 --show-bin-path)
bash .github/scripts/bundle-app.sh "$build_dir" "$app" "$output_dir/mlx/mlx/lib/mlx.metallib"
cp "$output_dir"/mlx/*.dist-info/licenses/LICENSE "$app/Contents/Resources/mlx-swift_Cmlx.bundle/LICENSE"
bash .github/scripts/sign-app.sh "$app"
bash .github/scripts/verify-app.sh "$app"

if [ -n "${NOTARY_KEY_PATH:-}" ]; then
  plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist" >/dev/null || { echo "Info.plist has no SUPublicEDKey, so this version could never update itself." >&2; exit 1; }
  ditto -c -k --keepParent "$app" "$output_dir/notarize.zip"
  xcrun notarytool submit "$output_dir/notarize.zip" --wait \
    --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID"
  # Fails if Apple rejected the app.
  xcrun stapler staple "$app"
  spctl --assess --type execute --verbose "$app"
fi

version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
dmg="$output_dir/Platon-Translate-$version.dmg"
ln -s /Applications "$output_dir/staging/Applications"
hdiutil create -volname "Platon Translate" -srcfolder "$output_dir/staging" -format UDZO "$dmg"
# Right after creating it, the system can still hold the image ("Resource temporarily unavailable").
for attempt in 1 2 3 4 5; do
  if hdiutil verify "$dmg"; then break; fi
  if [ "$attempt" -eq 5 ]; then echo "The disk image could not be verified." >&2; exit 1; fi
  sleep 3
done
(cd "$output_dir" && shasum -a 256 "$(basename "$dmg")" > SHA256.txt)
if [ -n "${SPARKLE_PRIVATE_KEY:-}" ]; then
  bash .github/scripts/write-appcast.sh "$app" "$dmg" "$output_dir/appcast.xml"
fi
printf 'Install candidate: %s\n' "$dmg"
