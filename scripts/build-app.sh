#!/bin/bash
# Builds Almost Human.app into build/. Usage: scripts/build-app.sh [debug|release]
# Always signs with the same certificate (ALMOSTHUMAN_SIGN_ID, else the name in the untracked file .signing-id), so macOS keeps the
# permissions after each build (BUG-02). Never falls back to ad-hoc: a missing certificate fails the build.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
SIGN_ID="${ALMOSTHUMAN_SIGN_ID:-$(cat .signing-id 2>/dev/null || echo "Almost Human Dev")}"
swift build -c "$CONFIG" --product AlmostHuman
BIN="$(swift build -c "$CONFIG" --show-bin-path)"
APP="build/Almost Human.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/AlmostHuman" "$APP/Contents/MacOS/AlmostHuman"
# Package resources (model configs etc.) built by dependencies.
for b in "$BIN"/*.bundle; do [ -e "$b" ] && cp -R "$b" "$APP/Contents/Resources/"; done
VERSION="$(tr -d '[:space:]' < VERSION)"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/almost-human-wake.wav Resources/almost-human-sleep.wav "$APP/Contents/Resources/"
cp Resources/sketch-library.json Resources/sketch-library-LICENSE.txt "$APP/Contents/Resources/"
sed "s/__VERSION__/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
# Debug symbols carry this Mac's folder paths, and so the user's name. Strip them, and stop if any are left.
strip -S "$APP/Contents/MacOS/AlmostHuman"
if grep -rqaF "$HOME/" "$APP"; then echo "$APP still has paths from $HOME in it. Don't share it."; exit 1; fi
codesign --force --deep --sign "$SIGN_ID" "$APP"
# BUG-02 check: macOS must see a certificate here, not a per-build hash.
codesign -d -r- "$APP" 2>&1 | grep -q "certificate leaf" || { echo "BUG-02: $APP is not signed with a stable certificate."; exit 1; }
echo "$PWD/$APP"
