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


class GoTestOnMacTests(unittest.TestCase):
    def test_every_go_package_with_tests_refuses_a_mac(self):
        line = 'import _ "github.com/twaldin/easl/conformance/nomac"'
        tests = [file for module in ("conformance", "easld") for file in ROOT.glob(f"{module}/**/*_test.go")]
        for directory in sorted({file.parent for file in tests}):
            guard = directory / "nomac_test.go"
            with self.subTest(directory=str(directory.relative_to(ROOT))):
                self.assertTrue(
                    guard.is_file() and line in guard.read_text(),
                    f"Add {guard.relative_to(ROOT)}: its package clause, then {line}",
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
                    check=False,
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


class NothingRanTests(unittest.TestCase):
    TESTS = ("WorkPanel", "MoveEscape", "ZoomCost", "ZoomCost", "BoardZoom", "BoardDiagonalScroll", "TileMove")

    def verify_mac(self, build=0, **codes):
        """Runs verify-mac.sh with silent tests that exit with `codes`. Returns its exit code and the tests that ran."""
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            (root / "scripts").mkdir()
            # On a Mac, Homebrew's python3 would run in place of the stand-in.
            script = (ROOT / "scripts/verify-mac.sh").read_text().replace("/opt/homebrew/bin", f"{root}/bin")
            (root / "scripts/verify-mac.sh").write_text(script)
            quiet = "#!/bin/sh\nexit 0\n"
            for name in ("scripts/dev.sh", "scripts/bundle.sh", "bin/sw_vers", "bin/git"):
                write_program(root / name, quiet)
            write_program(root / "bin/uname", "#!/bin/sh\necho Darwin\n")
            write_program(root / "bin/swift", f"#!/bin/sh\nexit {build}\n")
            cases = "".join(f"  Tests/{name}/*) exit {code} ;;\n" for name, code in codes.items())
            write_program(
                root / "bin/python3", f'#!/bin/sh\necho "$1" >> {root}/ran\ncase $1 in\n{cases}  *) exit 0 ;;\nesac\n'
            )
            env = {**os.environ, "HOME": str(root), "PATH": f"{root}/bin:{os.environ['PATH']}"}
            run = subprocess.run(
                ["bash", "scripts/verify-mac.sh"], check=False, cwd=root, env=env, capture_output=True, text=True
            )
            ran = (root / "ran").read_text().split() if (root / "ran").exists() else []
            return run.returncode, tuple(Path(path).parent.name for path in ran)

    def test_verify_mac_passes_only_after_every_test_ran(self):
        self.assertEqual(self.verify_mac(), (0, self.TESTS))

    def test_verify_mac_reports_a_failed_build_or_test_and_one_that_measured_nothing(self):
        self.assertEqual(self.verify_mac(build=1), (1, ()))
        self.assertEqual(self.verify_mac(WorkPanel=1), (1, self.TESTS))
        self.assertEqual(self.verify_mac(TileMove=1), (1, self.TESTS))
        self.assertEqual(self.verify_mac(ZoomCost=75), (75, self.TESTS))
        self.assertEqual(self.verify_mac(ZoomCost=75, TileMove=1), (1, self.TESTS))

    @unittest.skipUnless(shutil.which("flock"), "nightly.sh runs on Linux, which has flock")
    def test_nightly_does_not_report_a_pass_while_another_run_has_the_lock(self):
        with tempfile.TemporaryDirectory() as home:
            lock = Path(home, "easl-ci/nightly/lock")
            lock.parent.mkdir(parents=True)
            command = ["flock", str(lock), "bash", str(ROOT / "scripts/nightly.sh"), "--no-agent"]
            run = subprocess.run(command, check=False, env={**os.environ, "HOME": home}, capture_output=True, text=True)
            self.assertEqual(run.returncode, 75, run.stdout + run.stderr)


class MainActorIOTests(unittest.TestCase):
    def check(self, source):
        with tempfile.TemporaryDirectory() as temporary:
            if source:
                path = Path(temporary, "Sources/CanvasApp/Tile.swift")
                path.parent.mkdir(parents=True)
                path.write_text(source)
            command = ["python3", ROOT / "scripts/check-main-io.py", temporary]
            return subprocess.run(command, check=False, capture_output=True, text=True)

    def test_only_io_on_the_main_actor_fails(self):
        run = self.check(
            """final class Tile: NSView {
    func load() {
        let data = try? Data(contentsOf: url)
        Task { await offPool { try? Data(contentsOf: url) } }
        DispatchQueue.global(qos: .utility).async { [url] in try? Data(contentsOf: url) }
    }
    nonisolated func read() -> Data? { try? Data(contentsOf: url) } // Data(contentsOf: "{")
}
enum Files { static func read() -> Data? { try? Data(contentsOf: url) } }
"""
        )
        self.assertEqual(run.returncode, 1, run.stderr)
        flagged = [line.split(":")[1] for line in run.stderr.splitlines() if line.startswith("Sources/")]
        self.assertEqual(flagged, ["3"], run.stderr)

    def test_no_source_is_not_a_pass(self):
        self.assertEqual(self.check(None).returncode, 75)


if __name__ == "__main__":
    unittest.main()
