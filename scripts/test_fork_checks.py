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


def write_program(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(0o755)


class CheckHostTests(unittest.TestCase):
    def test_a_script_runs_the_same_on_the_host_and_over_ssh(self):
        script = 'pwd; printf "[%s]" "$@"; cat; echo; exit 7\n'
        for name in ("checkhost", "elsewhere"):
            with self.subTest(hostname=name), tempfile.TemporaryDirectory() as temporary:
                home = Path(temporary).resolve()
                write_program(home / "bin/hostname", f"#!/bin/sh\necho {name}\n")
                write_program(home / "bin/ssh", '#!/bin/bash\ntouch ~/used-ssh\ncd && exec bash -c "${@: -1}"\n')
                env = {**os.environ, "HOME": str(home), "PATH": f"{home}/bin:{os.environ['PATH']}"}
                run = subprocess.run(
                    [ROOT / "scripts/on-check-host.sh", "a b", "$c"],
                    env={**env, "EASL_CHECK_HOST": "someone@checkhost"},
                    cwd=ROOT,
                    input=script,
                    capture_output=True,
                    text=True,
                )
                self.assertEqual((run.returncode, run.stdout), (7, f"{home}\n[a b][$c]\n"), run.stderr)
                self.assertEqual((home / "used-ssh").exists(), name == "elsewhere")

    def test_no_check_script_has_its_own_way_to_the_host(self):
        for name in ("hearth-check.sh", "mac-check.sh", "nightly.sh"):
            text = (ROOT / "scripts" / name).read_text()
            self.assertNotRegex(text, r"\bssh\b", f"scripts/{name}: use scripts/on-check-host.sh")


if __name__ == "__main__":
    unittest.main()
