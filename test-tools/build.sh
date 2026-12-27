#!/usr/bin/env bash
# Temporary: the test app "Platon Update Test" with its own bundle identifier, update key and local feed.
set -euo pipefail
id=com.philippbev.SwiftTranslate.SignedTest
name="Platon Update Test"
out=.build/update-test
openssl=/opt/homebrew/opt/openssl@3/bin/openssl
[ -x "$openssl" ] || brew install openssl@3
mkdir -p "$out/mlx"
curl -fsSL --retry 3 -o "$out/mlx/w.whl" https://files.pythonhosted.org/packages/e7/a3/d8420d6f61fb704fd14be453eb1993baa01310155783c128739db3d7acd7/mlx_metal-0.32.5-py3-none-macosx_26_0_arm64.whl
echo "b63657c86bcdce634536717b2415464da7b944ef09134cb96e90b3dc8ad043eb  $out/mlx/w.whl" | shasum -a 256 -c -
unzip -q "$out/mlx/w.whl" -d "$out/mlx"
# A key only for this test
"$openssl" genpkey -algorithm ed25519 -outform DER -out "$out/key.der"
private=$(tail -c 32 "$out/key.der" | base64)
public=$("$openssl" pkey -inform DER -in "$out/key.der" -pubout -outform DER | tail -c 32 | base64)

entitlements=SwiftTranslate/Support/SwiftTranslate.entitlements
sed -i '' "s/com.philippbev.SwiftTranslate-/$id-/" "$entitlements"
swift build -c release --build-system native --arch arm64
build_dir=$(swift build -c release --build-system native --arch arm64 --show-bin-path)

make_app() { # FOLDER VERSION BUILD IDENTITY
  local app="$out/files/$1/$name.app" info
  mkdir -p "$out/files/$1"
  SWIFTTRANSLATE_BUILD_NUMBER="$3" bash .github/scripts/bundle-app.sh "$build_dir" "$app" "$out/mlx/mlx/lib/mlx.metallib"
  info="$app/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $id" -c "Set :CFBundleName $name" -c "Set :CFBundleDisplayName $name" \
    -c "Set :CFBundleShortVersionString $2" -c "Set :SUPublicEDKey $public" -c "Set :SUFeedURL http://localhost:8765/appcast.xml" \
    -c "Add :NSAppTransportSecurity dict" -c "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true" "$info"
  SIGNING_IDENTITY="$4" bash .github/scripts/sign-app.sh "$app"
  codesign --verify --deep --strict "$app"
}
make_app 1-adhoc-9.0.0 9.0.0 9000 -
make_app 2-signed-9.0.1 9.0.1 9001 "Developer ID Application"
make_app update 9.1.0 9100 "Developer ID Application"

mkdir "$out/files/feed"
dmg="$out/files/feed/Platon-Update-Test-9.1.0.dmg"
hdiutil create -volname "$name" -srcfolder "$out/files/update" -format UDZO "$dmg"
SPARKLE_PRIVATE_KEY="$private" bash .github/scripts/write-appcast.sh "$out/files/update/$name.app" "$dmg" "$out/files/feed/appcast.xml"
sed -i '' 's#url="[^"]*/#url="http://localhost:8765/#' "$out/files/feed/appcast.xml"
cat "$out/files/feed/appcast.xml"
rm -r "$out/files/update"
# Keeps the signatures' symbolic links
ditto -c -k "$out/files" "$out/update-test.zip"
