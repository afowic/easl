#!/usr/bin/env python3
"""Limits the CPU instructions that a step to the next tile or a pinch step costs in a running dev instance
(scripts/dev.sh start), on a board of notes with math. Usage: run.py tile-step | pinch

Each needs an instance of its own: after the tile steps a pinch cost from 42 to 50 for the same build, and in a new
instance 26.3 to 26.5. Instructions, not time: the count barely changes with what else the Mac is doing.

The limits are for a release build on the M5 in a 1200x760 window. The app draws no step animation in a window nobody
can see, so that state has its own limits. In a hidden window:
  tile-step  295 to 296 in 0.5.6, 380 to 382 in 0.5.2
  pinch      26.3 to 26.5 in 0.5.6, 40 to 41 in 0.5.0, 49 to 50 in 0.3.14
A pinch costs the same in a visible window: 25.6 in 0.5.6, 40 in 0.5.0. Exits 75, not measured, if the window is
covered or uncovered on the way.
"""
import ctypes
import struct
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from dev_instance import HOME, burst, call, dev, ready

# Million instructions, by whether the window is visible.
LIMITS = {"tile-step": {True: 7000, False: 340}, "pinch": {True: 32, False: 32}}
NOT_MEASURED = 75
PINCH_STEPS = 240
COLUMNS = 8
MATH = "\n\n".join(
    rf"$$\int_0^{{{n}}} \frac{{x^{n} + \sqrt{{x}}}}{{1 + e^{{-x}}}}\,dx = \sum_{{k=1}}^{{\infty}} \frac{{{n}}}{{k^2}}$$"
    for n in range(2, 7)
)


def instructions(pid):
    """Million instructions the process has retired: ri_instructions of proc_pid_rusage(RUSAGE_INFO_V4)."""
    buffer = ctypes.create_string_buffer(16 + 8 * 40)
    if ctypes.CDLL(None).proc_pid_rusage(pid, 4, buffer) != 0:
        raise RuntimeError(f"No process {pid}")
    return struct.unpack_from("<40Q", buffer.raw, 16)[29] / 1e6


def tile_step(pid, _):
    dev("input", "shortcut", "0", "--mods", "cmd")
    time.sleep(1.5)
    costs = []
    for _ in range(COLUMNS):
        start = instructions(pid)
        dev("input", "mainmenu", "View/Next Tile")
        time.sleep(1.5)
        costs.append(instructions(pid) - start)
    print("  tile steps:", ", ".join(f"{c:.0f}" for c in costs))
    return sum(costs[1:]) / (COLUMNS - 1)  # the first flies in from elsewhere on the board


def pinch(pid, rect):
    costs = []
    for _ in range(4):
        dev("input", "mainmenu", "View/Zoom to Fit")
        time.sleep(1.5)
        start = instructions(pid)
        log = burst("magnify", PINCH_STEPS, rect["w"] / 2, rect["h"] / 2, "0.02", "--oscillate", 30)
        costs.append((instructions(pid) - start) / PINCH_STEPS)
        low, high = map(float, log.split("DevInput.motion:")[1].split("zoom ")[1].split()[:2])
        assert high > 1.4 * low, f"The pinch did not zoom the board: {low}..{high}"
    print("  pinches:", ", ".join(f"{c:.1f}" for c in costs))
    return sum(costs[1:]) / (len(costs) - 1)  # the first warms the caches


MEASURES = {"tile-step": tile_step, "pinch": pinch}


def main():
    name = sys.argv[1]
    rect = ready()["rect"]
    pid = int((HOME / "pid").read_text())
    ops = [
        {"method": "object.create", "params": {
            "type": "note",
            "frame": {"x": rect["x"] + 340 * (i % COLUMNS), "y": rect["y"] + 440 * (i // COLUMNS), "w": 300, "h": 400},
            "props": {"title": f"zoom {i}", "markdown": MATH}}}
        for i in range(48)
    ]
    call("object.batch", ops=ops)
    time.sleep(3)
    visible = call("view.get")["visible"]
    cost = MEASURES[name](pid, rect)
    if call("view.get")["visible"] != visible:
        print("NOT MEASURED: the window was covered or uncovered during the test")
        sys.exit(NOT_MEASURED)
    print("  window", "visible" if visible else "hidden")
    limit = LIMITS[name][visible]
    over = cost > limit
    print(f"{'FAIL' if over else 'PASS'} {name} costs {cost:.1f} M instructions (limit {limit} M)")
    sys.exit(over)


if __name__ == "__main__":
    main()
