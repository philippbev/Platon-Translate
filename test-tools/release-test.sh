#!/usr/bin/env bash
# Temporary: checks the notarized package the way a Mac treats a download.
set -uo pipefail
fails=0; ok() { if [ "$1" = 0 ]; then echo "PASS $2"; else echo "FAIL $2"; fails=$((fails+1)); fi; }
shot() { perl -e 'alarm 20; exec @ARGV' screencapture -x "$PWD/$1.png" || true; }
app="/Applications/Platon Translate.app"
defaults write -g AppleLanguages '("de-DE")'
if [ "${1:-}" = brew ]; then
  HOMEBREW_NO_AUTO_UPDATE=1; brew tap philippbev/platon-translate https://github.com/philippbev/Platon-Translate
  brew trust philippbev/platon-translate 2>/dev/null || true
  brew install --cask philippbev/platon-translate/platon-translate; ok $? "brew install"
  brew info --cask philippbev/platon-translate/platon-translate
  curl -fsSL https://github.com/philippbev/Platon-Translate/releases/latest/download/appcast.xml -o appcast.xml; ok $? "public appcast"; cat appcast.xml
else
  cat appcast.xml SHA256.txt; shasum -a 256 -c SHA256.txt; ok $? checksum
  dmg=$(ls *.dmg)
  key=$(unzip -p notarize.zip "Platon Translate.app/Contents/Info.plist" > i.plist; plutil -extract SUPublicEDKey raw i.plist)
  (printf '302a300506032b6570032100' | xxd -r -p; echo "$key" | base64 -d) > pub.der
  sed -n 's/.*edSignature="\([^"]*\)".*/\1/p' appcast.xml | base64 -d > sig
  /opt/homebrew/opt/openssl@3/bin/openssl pkeyutl -verify -pubin -inkey pub.der -keyform DER -rawin -in "$dmg" -sigfile sig; ok $? "update signature fits the key in the app"
  [ "$(stat -f %z "$dmg")" = "$(sed -n 's/.*length="\([0-9]*\)".*/\1/p' appcast.xml)" ]; ok $? "length in the appcast"
  mkdir m; hdiutil attach -nobrowse -mountpoint m "$dmg" >/dev/null; ditto "m/Platon Translate.app" "$app"; hdiutil detach m >/dev/null
  xattr -w com.apple.quarantine "0081;$(printf %x "$(date +%s)");Safari;$(uuidgen)" "$app"
fi
echo "quarantine: $(xattr -p com.apple.quarantine "$app" 2>&1)"
codesign --verify --deep --strict "$app"; ok $? codesign
xcrun stapler validate "$app"; ok $? "notarization ticket attached"
spctl --assess --type execute -vv "$app"; ok $? Gatekeeper
plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"; plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"
(open "$app" &); sleep 20; shot r1-first-open
# The normal question for downloads has an "Open" button; the block for unknown apps does not.
osascript -e 'tell application "System Events" to keystroke return' 2>&1 | head -1; sleep 15; shot r2-after-return
pgrep -fl "Platon Translate.app/Contents/MacOS"; ok $? "app runs"
echo "FAILED CHECKS: $fails"; exit "$fails"
