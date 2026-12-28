#!/bin/bash
# Checks the Homebrew cask without a Mac: syntax, download and checksum.
set -euo pipefail
cask="${1:-Casks/platon-translate.rb}"
ruby -c "$cask"
version=$(sed -nE 's/^  version "([^"]+)"$/\1/p' "$cask")
expected=$(sed -nE 's/^  sha256 "([0-9a-f]{64})"$/\1/p' "$cask")
url=$(sed -nE 's/^  url "([^"]+)"$/\1/p' "$cask")
[ -n "$version" ] && [ -n "$expected" ] && [ -n "$url" ] || { echo "version, sha256 or url is missing in $cask"; exit 1; }
url=${url//'#{version}'/$version}
echo "Downloading $url"
file=$(mktemp)
trap 'rm -f "$file"' EXIT
curl -fsSL --retry 3 -o "$file" "$url"
actual=$(sha256sum "$file" | cut -d' ' -f1)
if [ "$actual" != "$expected" ]; then
  echo "Checksum is wrong: cask $expected, download $actual"
  exit 1
fi
echo "Checksum of $version is right"
