#!/usr/bin/env bash
# Writes the update feed for one DMG. The app reads it from the latest GitHub release.
# SPARKLE_PRIVATE_KEY signs the DMG, so the app only installs updates from us.
set -euo pipefail
if [ "$#" -ne 3 ]; then
  echo "Usage: bash .github/scripts/write-appcast.sh APP DMG OUTPUT_XML" >&2
  exit 2
fi
info="$1/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$info")
build=$(plutil -extract CFBundleVersion raw "$info")
minimum=$(plutil -extract LSMinimumSystemVersion raw "$info")
# Prints sparkle:edSignature="…" length="…"
signature=$(printf '%s' "$SPARKLE_PRIVATE_KEY" | .build/artifacts/sparkle/Sparkle/bin/sign_update --ed-key-file - "$2")
[[ "$signature" == sparkle:edSignature=* ]] || { echo "The update could not be signed." >&2; exit 1; }
cat > "$3" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Platon Translate</title>
    <item>
      <title>$version</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/philippbev/Platon-Translate/releases/download/v$version/$(basename "$2")" type="application/octet-stream" $signature />
    </item>
  </channel>
</rss>
XML
