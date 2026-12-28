#!/usr/bin/env bash
# Temporary: checks the notarized package the way a Mac treats a download.
set -uo pipefail
fails=0; ok() { if [ "$1" = 0 ]; then echo "PASS $2"; else echo "FAIL $2"; fails=$((fails+1)); fi; }
shot() { perl -e 'alarm 20; exec @ARGV' screencapture -x "$PWD/$1.png" || true; }
app="/Applications/Platon Translate.app"
defaults write -g AppleLanguages '("de-DE")'
if [ "${1:-}" = brew ]; then
  export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1
  cask=philippbev/platon-translate/platon-translate
  brew tap philippbev/platon-translate https://github.com/philippbev/Platon-Translate; ok $? "brew tap"
  tap=$(brew --repository philippbev/platon-translate)
  brew install --cask $cask; ok $? "install 1.1.1"
  plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"
  git -C "$tap" fetch -q origin claude/homebrew-1.2.0 && git -C "$tap" checkout -q FETCH_HEAD
  brew upgrade --cask $cask; ok $? "upgrade"
  [ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = 1.2.0 ]; ok $? "upgrade leads to 1.2.0"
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
brew install cliclick >/dev/null 2>&1
size=$(osascript -l JavaScript -e 'ObjC.import("AppKit"); const f=$.NSScreen.mainScreen.frame; f.size.width+" "+f.size.height')
cliclick "c:$(python3 -c "w,h=map(float,'$size'.split());print(f'{int(w*.5575)},{int(h*.4883)}')")"; sleep 20; shot r2-after-open
pgrep -fl "Platon Translate.app/Contents/MacOS"; ok $? "app runs"
echo "FAILED CHECKS: $fails"; exit "$fails"
