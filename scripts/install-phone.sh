#!/bin/zsh
# Installs Almost Human's phone engine (optional). It is a separate program with its own licence (phone-helper/LICENSE).
# Run once; Almost Human finds it in ~/Library/Application Support/Almost Human/phone. Without it, nothing about phone calls starts.
set -e
cd "$(dirname "$0")/../phone-helper"
[ -d SDK/pkg/XCF ] || ./fetch-sdk.sh
swift build -c release 2>&1 | tail -3
out="$HOME/Library/Application Support/Almost Human/phone"
rm -rf "$out"; mkdir -p "$out"
cp .build/release/almost-human-phone-helper "$out/"
cp -R .build/release/*.framework "$out/"
cp LICENSE "$out/LICENSE"
echo "Phone engine installed. In Almost Human: Settings, Phone."
