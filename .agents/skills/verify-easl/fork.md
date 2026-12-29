# Verify easl on the fork's Mac

There is no guest VM. A private copy of the app runs on the M5 itself, in its own home, beside the app the user works in.

## Run the checks

- For a pushed commit, from any machine: `scripts/mac-check.sh [REVISION]`. It runs on the M5 through Hearth and sets the commit status `mac`, which `main` requires.
- In a checkout on the M5: `scripts/verify-mac.sh [panel] [move] [zoom]`.

| Area | What it checks | Feature |
| --- | --- | --- |
| `panel` | Work Panel layout, keys and zoom animation, in a test window | [Work Panel](features/work-panel.md) |
| `move` | A tile dragged by its body, one undo, and Escape during a drag | [Move tool](features/move-tool.md) |
| `zoom` | Zoom limits, diagonal panning, and the cost of a pinch and of a step to the next tile | [Zoom](features/zoom.md) |

These cover part of each feature. For the rest, drive the app by hand, and name what you did not test.

## Drive the app by hand

```sh
work=$(mktemp -d /tmp/easl-mac.XXXXXX)
export EASL_DEV_HOME="$work/home" EASL_DEV_APP="$PWD/.build/verify.app" EASL_DEV_EXTERNAL_OPEN=log
mkdir -p "$EASL_DEV_HOME" "$work/board"
echo '{"dismissed":true}' > "$EASL_DEV_HOME/get-started.json"
scripts/dev.sh start "$work/board"   # after scripts/verify-mac.sh zoom, which builds verify.app
scripts/dev.sh input shortcut h
scripts/dev.sh snapshot "$work/panel.png"
scripts/dev.sh stop; rm -rf "$work"
```

Then follow the feature file. Where it says guest, lane or CuaDriver, use this instance and `scripts/dev.sh`.

## Rules

- Set `EASL_DEV_HOME` for every command. It is what keeps an instance off the user's boards and browser profile.
- Never launch, quit or drive `/Applications/easl.app` or Easl Desktop. Stop your instance with `scripts/dev.sh stop`, never with `pkill`.
- Do not activate the app or move windows. The user may be working. The instance stays in the background, where menu items that follow the key window are disabled, so replay the shortcut instead.
- Never run the video codec suites here: they can panic this Mac's kernel. `scripts/verify-mac.sh` runs none of them.
- One agent at a time: before you start, look for another agent's instance with `pgrep -fl 'easl.app/Contents/MacOS/Easl'`.
