#!/bin/zsh
# The only way Almost Human gets installed: every test (each old bug has one) must pass three runs in a row,
# then a release build replaces /Applications/Almost Human.app. See BUGS.md and docs/RELEASE_CHECKLIST.md.
set -e
cd "$(dirname "$0")/.."
scripts/check-mic-lock.sh || { echo "NOT INSTALLED: mic files are locked (BUG-01)."; exit 1; }
for i in 1 2 3; do
  if ! swift test > /tmp/almost-human-check.txt 2>&1 || grep -q "✘" /tmp/almost-human-check.txt; then
    echo "NOT INSTALLED: tests failed on run $i:"; grep -E "✘|error:" /tmp/almost-human-check.txt | head -20; exit 1
  fi
done
grep "Test run with" /tmp/almost-human-check.txt
scripts/build-app.sh release > /tmp/almost-human-build.txt 2>&1 || { echo "NOT INSTALLED: build failed"; tail -20 /tmp/almost-human-build.txt; exit 1; }
osascript -e 'quit app "Almost Human"' 2>/dev/null || true
sleep 1
rm -rf "/Applications/Almost Human.app"
cp -R "build/Almost Human.app" /Applications/
open "/Applications/Almost Human.app"
echo "Installed and started."
