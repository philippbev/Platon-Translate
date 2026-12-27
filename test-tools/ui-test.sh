#!/usr/bin/env bash
# Temporary: 9.0.0 (ad hoc) -> 9.0.1 (Developer ID) by hand -> 9.1.0 by a click on "Aktualisieren".
set -uo pipefail
work="$PWD"; files="$work/files"; id=com.philippbev.SwiftTranslate.SignedTest
app="/Applications/Platon Update Test.app"
prefs="$HOME/Library/Containers/$id/Data/Library/Preferences/$id"
model="$HOME/.lmstudio/models/lmstudio-community/gemma-4-E4B-it-MLX-4bit"
fails=0
check() { if [ "$2" = "$3" ]; then echo "PASS $1: $2"; else echo "FAIL $1: got '$2', expected '$3'"; fails=$((fails+1)); fi; }
shot() { perl -e 'alarm 20; exec @ARGV' screencapture -x "$work/$1.png" || true; }
script() { perl -e 'alarm 60; exec @ARGV' osascript -e "$1" 2>&1 || true; }
key() { script "tell application \"System Events\" to $1"; }
version() { plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"; }
running() { pgrep -f "$app/Contents/MacOS/SwiftTranslate" | head -1; }
start() { (open "$app" &); sleep "${1:-15}"; }
quit() { script "tell application id \"$id\" to quit"; sleep 4; [ -z "$(running)" ] || pkill -f "$app/Contents/MacOS"; sleep 2; }
get() { defaults read "$prefs" "$1" 2>/dev/null || echo "(none)"; }
# Clicks at a share of the screen's width and height, taken from the pictures of the first run
screen=$(osascript -l JavaScript -e 'ObjC.import("AppKit"); const f=$.NSScreen.mainScreen.frame; f.size.width+" "+f.size.height')
echo "screen $screen"
click() { local p; p=$(python3 -c "import sys;w,h=map(float,'$screen'.split());print(f'{int(w*$2)},{int(h*$3)}')"); echo "click '$1' at $p"; cliclick "m:$p" w:300 "c:$p"; }
folder=(0.786 0.288); update=(0.933 0.274); insettings=(0.6636 0.929)
history_has() { defaults export "$prefs" - | python3 -c "
import plistlib,sys
sys.exit(0 if any(sys.argv[1].encode() in (v if isinstance(v,bytes) else str(v).encode()) for v in plistlib.loads(sys.stdin.buffer.read()).values()) else 1)" "$1"; }
wait_loaded() { sleep 60; }
translate() { # TEXT MARKER
  open "$app"; sleep 3; key "keystroke \"$1\""
  for i in $(seq 150); do sleep 10; if history_has "$2"; then echo "PASS translation of '$2' after about $((i*10)) s"; return; fi; done
  echo "FAIL no translation of '$2' after 25 min"; fails=$((fails+1)); }
state() { echo "--- $1: version $(version), pid $(running)"; ps -o rss=,etime= -p "$(running)"; defaults read "$prefs" | cut -c1-200; }

defaults write -g AppleLanguages '("de-DE")'
defaults write com.apple.dock autohide -bool true; killall Dock
which cliclick || brew install cliclick >/dev/null 2>&1
df -h / | tail -1; sysctl -n hw.memsize
mkdir -p "$model"
base=https://huggingface.co/lmstudio-community/gemma-4-E4B-it-MLX-4bit/resolve/ce713a0013bb7090305edfb8e3773a07ccae35c1
sed -n '/files: \[/,/\]/p' "$GITHUB_WORKSPACE/SwiftTranslate/Core/LocalModel/ModelDownloader.swift" | grep -oE '"[A-Za-z0-9_.-]+\.(json|jinja|safetensors|txt|model)"' | tr -d '"' | sort -u | while read -r f; do curl -fsSL --retry 3 -o "$model/$f" "$base/$f" || echo "download of $f failed"; done
ls -la "$model"
(cd "$files/feed" && python3 -m http.server 8765 --bind localhost > "$work/server.log" 2>&1 &)

echo "=== 9.0.0, ad hoc"
ditto "$files/1-adhoc-9.0.0/Platon Update Test.app" "$app"
start 20; shot 01-first-start
click "Ordner wählen…" "${folder[@]}"; sleep 6; shot 02-open-panel; key 'keystroke return'; sleep 3; shot 03-chosen
for i in $(seq 120); do [ "$(get localModelBookmark)" != '(none)' ] && break; sleep 5; done; echo "model folder saved after $((i*5)) s"
 shot 04-loaded
translate "Der Zug kommt heute leider zu spaet." Zug; shot 05-translated
quit
defaults write "$prefs" textFont sfPro
# This Mac has only 7 GB of memory, so the clicks happen without Gemma.
defaults write "$prefs" localModelUnloaded -bool true
defaults write "$prefs" autoTranslateOnPaste -bool false
word=$(printf '[{"id":"11111111-2222-3333-4444-555555555555","source":"Termin","replaced":"appointment","preferred":"meeting","from":"de","to":"en"}]' | xxd -p | tr -d '\n')
defaults write "$prefs" wordPreferences_v1 -data "$word"
bookmark=$(get localModelBookmark); state before

echo "=== 9.0.1, Developer ID, replaced by hand"
rm -rf "$app"; ditto "$files/2-signed-9.0.1/Platon Update Test.app" "$app"
start 20; shot 06-signed-start; open "$app"; sleep 3; shot 07-signed-panel; state signed
check "font kept" "$(get textFont)" sfPro
check "model folder kept" "$(get localModelBookmark)" "$bookmark"
check "setting kept" "$(get autoTranslateOnPaste)" 0
history_has Zug && echo "PASS history kept" || { echo "FAIL history lost"; fails=$((fails+1)); }
history_has Termin && echo "PASS word kept" || { echo "FAIL word lost"; fails=$((fails+1)); }
echo "=== Update by a click"
open "$app"; sleep 3; key 'keystroke "," using command down'; sleep 4; shot 09-settings
click "Jetzt suchen" "${insettings[@]}"; sleep 10; shot 10-offered; old=$(running)
click Aktualisieren "${insettings[@]}"; sleep 2; shot 11-installing
for i in $(seq 60); do sleep 3; [ "$(version 2>/dev/null)" = 9.1.0 ] && [ -n "$(running)" ] && [ "$(running)" != "$old" ] && break; done
echo "waited $((i*3)) s"; sleep 10; shot 12-after-update; state updated
check "installed version" "$(version)" 9.1.0
new=$(running); [ -n "$new" ] && [ "$new" != "$old" ] && echo "PASS started again by itself ($old -> $new)" || { echo "FAIL not restarted ($old -> $new)"; fails=$((fails+1)); }
codesign --verify --deep --strict "$app" && codesign -dv "$app" 2>&1 | grep -E "TeamIdentifier|flags"
check "font kept after update" "$(get textFont)" sfPro
history_has Termin && echo "PASS word kept after update"
echo "=== Gemma in the signed app, from the folder chosen in the ad-hoc version"
check "model folder kept after update" "$(get localModelBookmark)" "$bookmark"
quit; defaults write "$prefs" localModelUnloaded -bool false
start 60; translate "Der Termin mit dem Team ist morgen um zehn Uhr." Team; shot 13-updated-translated
defaults export "$prefs" - | python3 -c "import plistlib,sys; h=plistlib.loads(sys.stdin.buffer.read())['history_v1']; print(h.decode()[:600]); sys.exit(0 if b'meeting' in h.lower() else 1)" && echo "PASS own word used" || { echo "FAIL own word not used"; fails=$((fails+1)); }
cat "$work/server.log"
log show --last 60m --style compact --predicate 'subsystem == "com.philippbev.SwiftTranslate" OR process == "Autoupdate" OR subsystem CONTAINS "sparkle"' | tail -60 | cut -c1-300
ls ~/Library/Logs/DiagnosticReports | grep -iE "swifttr|autoupd|updater" || echo "no crash"
echo "FAILED CHECKS: $fails"
exit "$fails"
