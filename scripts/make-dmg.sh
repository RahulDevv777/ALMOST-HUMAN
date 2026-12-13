#!/bin/bash
# Makes dist/Almost-Human.dmg from build/Almost Human.app: the app, the Applications folder and the arrow between them.
# Resources/dmg holds the window's background and Finder layout; the layout expects the volume name "Almost Human".
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
cp -Rp "build/Almost Human.app" "$T/"
ln -s /Applications "$T/Applications"
mkdir "$T/.background"
cp Resources/dmg/background.png "$T/.background/bg.png"
cp Resources/dmg/DS_Store "$T/.DS_Store"
mkdir -p dist
hdiutil create -quiet -volname "Almost Human" -srcfolder "$T" -ov -format UDZO dist/Almost-Human.dmg
echo "$PWD/dist/Almost-Human.dmg"
