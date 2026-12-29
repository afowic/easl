#!/usr/bin/env python3
"""Drags a tile by its body with the Move tool in a running dev instance (scripts/dev.sh start).

The instance stays in the background, where menu items that follow the key window are disabled, so this uses keys.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from dev_instance import call, dev, ready, viewport, wait_for

DX, DY = 160, 80
TITLE_BAR = 28  # replayed points count from the top of the window, the viewport from below it


def frame(tile):
    return call("object.get", id=tile)["object"]["frame"]


def drag_body(tile, dx, dy):
    view, at = viewport(), frame(tile)
    x = (at["x"] + at["w"] / 2 - view["rect"]["x"]) * view["zoom"]
    y = (at["y"] + at["h"] / 2 - view["rect"]["y"]) * view["zoom"]
    y += TITLE_BAR
    dev("input", "drag", x, y, x + dx * view["zoom"], y + dy * view["zoom"])


def main():
    rect = ready()["rect"]
    x, y = rect["x"] + rect["w"] / 4, rect["y"] + rect["h"] / 4
    tiles = [
        call("object.create", type="note", frame={"x": x + i * 280, "y": y, "w": 240, "h": 160},
             props={"title": f"move {i}", "markdown": "body"})["object"]["id"]
        for i in range(2)
    ]
    before = [frame(t) for t in tiles]
    try:
        dev("input", "shortcut", "m")
        drag_body(tiles[0], DX, DY)
        want = {**before[0], "x": before[0]["x"] + DX, "y": before[0]["y"] + DY}
        close = lambda f: all(abs(f[k] - want[k]) <= 12 for k in want)  # the board snaps to its grid
        moved = wait_for(lambda: frame(tiles[0]), close, f"Drag of {DX},{DY} from {before[0]}")
        assert frame(tiles[1]) == before[1], "The drag moved the other tile too"
        print(f"PASS Move drags a tile by its body: {before[0]} -> {moved}")
        dev("input", "shortcut", "z", "--mods", "cmd")
        wait_for(lambda: frame(tiles[0]), lambda f: f == before[0], "One undo did not restore the frame")
        print("PASS one undo restores the frame")
    finally:
        dev("input", "shortcut", "v")
        for tile in tiles:
            call("object.delete", id=tile)


if __name__ == "__main__":
    main()
