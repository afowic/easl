#!/usr/bin/env python3
"""Print the X11 proofs of Easl Desktop that one of several machines runs, so that all take about as long.
Usage: scripts/proof-part.py PART PARTS   (PART counts from 0)"""

import sys
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "clients/desktop/tests"))

from prove_all_x11 import proofs

# The seconds that the long ones take on GitHub's runner, and that any other takes on average.
SECONDS = {
    "x11:answer": 234,
    "x11:find-inspect": 170,
    "m12": 153,
    "work_panel": 139,
    "host_ports": 130,
    "m8": 112,
    "live_web": 104,
    "m13": 102,
    "m11": 92,
    "x11:notes": 72,
    "client_link": 69,
    "scroll": 68,
    "changes_actions": 64,
    "m10": 64,
    "code_nav": 58,
    "install": 56,
}
OTHER = 24


def split(names, parts):
    """Each proof, the longest first, goes to the part that has the least to do."""
    loads = [(0, part, []) for part in range(parts)]
    for name in sorted(names, key=lambda name: -SECONDS.get(name, OTHER)):
        load, part, chosen = min(loads)
        loads[part] = (load + SECONDS.get(name, OTHER), part, [*chosen, name])
    return [chosen for _, _, chosen in loads]


if __name__ == "__main__":
    print(*split(proofs(), int(sys.argv[2]))[int(sys.argv[1])])
