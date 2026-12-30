# Work Panel

A docked panel with what needs the user, running jobs and open pull requests. Only the fork's Mac app has it.

## Sub-features

- `panel-open` opens and closes it with H on the board, View > Work Panel, and Work in the tile bar.
- `panel-navigate` moves through sections and rows with the arrow keys, folds them, and closes in layers with Escape.
- `panel-feed` shows `~/.config/easl/work.json`, or open pull requests when there is none.

## Driving it with dev.sh

1. Run `scripts/verify-mac.sh panel`. It covers layout, opacity and keys in a test window.
2. In a private instance, `scripts/dev.sh input shortcut h`, then `scripts/dev.sh snapshot`. The panel is docked and the board does not show through it. Press H again: the board has its old size.

## Gotchas

- The feed reads the user's real `work.json` and `gh` login, also in a private instance. Never run a job's action from the panel, and check a picture for private data before you post it.
- H types an H while a text field or a terminal has the keyboard.
- `Sources/CanvasCore/WorkPanelState.swift` holds the state and `Sources/CanvasApp/Work/WorkPanel.swift` the view.
