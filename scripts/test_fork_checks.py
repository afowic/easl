"""The fork's own check scripts, run with stand-ins for the machines they use."""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class LineEndingTests(unittest.TestCase):
    def test_every_checkout_has_lf(self):
        paths = ["scripts/dev.sh", "easld/go.mod", "Tests/TileMove/run.py"]
        out = subprocess.check_output(["git", "check-attr", "eol", "--", *paths], cwd=ROOT, text=True)
        self.assertEqual(
            out.splitlines(), [f"{path}: eol: lf" for path in paths], "Keep '* text=auto eol=lf' in .gitattributes"
        )


if __name__ == "__main__":
    unittest.main()
