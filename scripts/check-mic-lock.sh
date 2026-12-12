#!/bin/zsh
# The listening and Right Shift code the owner accepted is locked (BUGS.md BUG-01). Fails if it differs from tag mic-locked-v1.
cd "$(dirname "$0")/.."
LOCKED=(Sources/AlmostHumanMac/Session/TurnCoordinator.swift Sources/AlmostHumanMac/Audio Sources/AlmostHumanMac/Hotkey)
if ! git rev-parse -q --verify refs/tags/mic-locked-v1 >/dev/null; then
  echo "MIC LOCK: tag mic-locked-v1 is missing."; exit 1
fi
changed=$( { git diff --name-only refs/tags/mic-locked-v1 -- $LOCKED; git ls-files --others --exclude-standard -- $LOCKED; } )
# Right Shift reaches her through this one line outside the locked folders.
WIRE='hotkey = HotkeyMonitor { [weak self] in self?.wakeUp { $0.toggle() } }'
grep -qF -- "$WIRE" Sources/AlmostHuman/AppModel.swift || changed+=$'\n'"Sources/AlmostHuman/AppModel.swift (the Right Shift line)"
grep -qF -- 'hotkey?.start()' Sources/AlmostHuman/AppModel.swift || changed+=$'\n'"Sources/AlmostHuman/AppModel.swift (the line that starts the Right Shift watch)"
if [[ -n "$changed" ]]; then
  if [[ "$MIC_CHANGE_APPROVED" == 1 ]]; then echo "MIC LOCK: changed with the owner's OK:"; echo "$changed"; exit 0; fi
  echo "MIC LOCK: the locked mic files changed:"; echo "$changed"
  echo "Undo: git checkout mic-locked-v1 -- $LOCKED"
  echo "A Right Shift line in AppModel.swift: put it back by hand (git diff mic-locked-v1 -- Sources/AlmostHuman/AppModel.swift)."; exit 1
fi
echo "MIC LOCK: ok"
