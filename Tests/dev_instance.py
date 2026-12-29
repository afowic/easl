"""Talks to the instance scripts/dev.sh started at EASL_DEV_HOME."""
import json
import os
import re
import socket
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HOME = Path(os.environ["EASL_DEV_HOME"])
LOG = HOME / "app.log"


def dev(*args):
    return subprocess.check_output([ROOT / "scripts/dev.sh", *map(str, args)], cwd=ROOT, timeout=20, text=True)


def call(method, **params):
    with socket.socket(socket.AF_UNIX) as channel:
        channel.settimeout(20)
        channel.connect(str(HOME / "easl.sock"))
        channel.sendall(json.dumps({"id": 1, "method": method, "params": params}).encode() + b"\n")
        with channel.makefile("rb") as stream:
            reply = json.loads(stream.readline())
    if "error" in reply:
        raise RuntimeError(f"{method}: {reply['error']}")
    return reply["result"]


def wait_for(get, matches, what, timeout=10):
    deadline = time.monotonic() + timeout
    while not matches(value := get()):
        if time.monotonic() >= deadline:
            raise AssertionError(f"{what}: {value!r}")
        time.sleep(0.05)
    return value


def viewport():
    return call("view.get")["viewport"]


def ready():
    def view():
        try:
            return viewport()
        except RuntimeError as error:
            if "not_found" in str(error) or "unavailable" in str(error):
                return None
            raise

    return wait_for(view, lambda v: v and v["rect"]["w"] > 0, "No viewport")


def burst(kind, count, *args):
    """Replays `count` input steps and returns what app.log said of them."""
    offset = LOG.stat().st_size
    dev("input", kind, *args, "--repeat", count)
    done = re.compile(rf"DevInput: burst of {count} {kind} took")

    def text():
        with LOG.open("rb") as stream:
            stream.seek(offset)
            return stream.read().decode(errors="replace")

    return wait_for(text, done.search, f"{count} {kind} steps did not finish", 60)
