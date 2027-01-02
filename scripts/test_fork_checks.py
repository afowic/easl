"""The fork's own check scripts, run with stand-ins for the machines they use."""

import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "scripts/desktop_check"))

import check  # noqa: E402
import github  # noqa: E402
import job  # noqa: E402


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


class DesktopCheckTests(unittest.TestCase):
    def workflows(self):
        return [(ROOT / ".github/workflows" / name).read_text() for name in ("desktop.yml", "desktop-proofs.yml")]

    def conclude(self, results, workflows=None, **options):
        """desktop-check.sh's exit code and report, when each job that `results` does not name passes."""
        jobs, problems = check.plan(*(workflows or self.workflows()))
        said = []

        def execute(spec):
            return dict(results.get(spec["id"], {"status": "PASS"}))

        code, said_by_status = check.conclude(jobs, problems, execute, say=said.append, **options)
        return code, "\n".join([*said, said_by_status])

    def test_the_workflows_here_have_no_job_that_cannot_run(self):
        jobs, problems = check.plan(*self.workflows())
        self.assertEqual(problems, [], "Teach scripts/desktop_check what the workflows now use")
        self.assertEqual({job["machine"] for job in jobs}, {"linux", "mac", "windows"})
        self.assertTrue(any(job["proofs"] for job in jobs))

    def test_it_passes_only_if_every_job_ran_and_passed(self):
        self.assertEqual(self.conclude({})[0], 0)
        lost = check.result_of("Hearth job cancelled: no worker")
        self.assertEqual(self.conclude({"windows-x64": lost})[0], 75)
        self.assertEqual(self.conclude({"windows-x64": lost, "proofs": {"status": "FAIL"}})[0], 1)
        self.assertEqual(self.conclude({}, only=["proofs", "linux-x64"])[0], 75)

    def test_what_it_cannot_run_is_not_a_pass(self):
        desktop, proofs = self.workflows()
        for workflows in (
            (desktop.replace("platform: linux-x64", "platform: linux-arm64"), proofs),
            (desktop.replace("actions/setup-go@v6", "actions/setup-java@v5"), proofs),
            (desktop, proofs + "\n  extra:\n    runs-on: ubuntu-24.04\n"),
            (desktop, None),
        ):
            with self.subTest():
                code, report = self.conclude({}, workflows)
                self.assertEqual(code, 75, report)
                self.assertIn("NOT RUN", report)

    def proofs_failed(self, message="wrong size", **more):
        return {"status": "FAIL", "proofs": {"x11": "FAIL", "m6": "PASS"}, "failed": [f"x11: {message}"],
                "complete": True, **more}

    def test_what_passes_on_the_rerun_passes_and_is_named(self):
        passed = {"status": "PASS", "proofs": {"x11": "PASS"}}
        code, report = self.conclude({"proofs": self.proofs_failed(), "rerun": passed}, base="0" * 40)
        self.assertEqual(code, 0, report)
        self.assertIn("\nEvery job ran and passed, on rerun: x11", report)
        self.assertNotIn("Running base", report)
        code, report = self.conclude({"macos-arm64": {"status": "FAIL", "failed": ["tests::a"]}})
        self.assertEqual(code, 0, report)
        self.assertIn("on rerun: macos-arm64", report)
        self.assertNotIn("Running desktop linux-x64 again", report)
        flaky = {"macos-arm64": {"status": "FAIL"}, "proofs": self.proofs_failed(), "rerun": passed}
        self.assertEqual(self.conclude(flaky, base="0" * 40)[0], 0)
        # Proofs that were cut short did not all pass, whatever the rerun says.
        cut = self.proofs_failed(complete=False)
        self.assertEqual(self.conclude({"proofs": cut, "rerun": passed}, base="0" * 40)[0], 1)
        failed = {"status": "FAIL", "failed": ["tests::a"]}
        self.assertEqual(self.conclude({"macos-arm64": failed, "macos-arm64-again": failed})[0], 1)
        code, report = self.conclude({"macos-arm64": failed, "linux-x64": failed})
        self.assertEqual(code, 1)
        self.assertNotIn(" again on ", report)

    def test_a_base_that_fails_otherwise_does_not_excuse_the_change(self):
        failed = self.proofs_failed
        results = {"proofs": failed("size 1200x863"), "rerun": failed("size 1200x863"),
                   "base": failed("ink not centered")}
        report = self.conclude(results, base="0" * 40)[1]
        self.assertIn("x11: size 1200x863  [failed again on rerun; fails on base too, with another message]", report)
        self.assertIn("\nA job failed", report)
        report = self.conclude({**results, "base": failed("size 1100x800")}, base="0" * 40)[1]
        self.assertIn("x11: size 1200x863  [failed again on rerun; fails on base too]", report)
        self.assertIn("\nOnly base failures: x11", report)
        same = {name: failed() for name in ("proofs", "rerun", "base")}
        for other in ({"status": "FAIL", "failed": ["tests::a"]}, {"status": "FAIL"}, {"status": "NOT RUN"}):
            code, report = self.conclude({**same, "windows-x64": other, "windows-x64-again": other}, base="0" * 40)
            self.assertEqual(code, 1)
            self.assertIn("\nA job failed", report)

    def test_a_second_check_runs_only_what_did_not_pass(self):
        kept, lost = {}, {"status": "NOT RUN", "reason": "no worker"}
        failed = {name: self.proofs_failed() for name in ("proofs", "rerun")}
        self.assertEqual(self.conclude({**failed, "windows-x64": lost}, kept=kept)[0], 1)
        code, report = self.conclude({"rerun": {"status": "PASS", "proofs": {"x11": "PASS"}}}, kept=kept)
        self.assertEqual(code, 0, report)
        ran = [line for line in report.splitlines() if line.startswith("Running ")]
        self.assertEqual([line.split(" on ")[0] for line in ran], ["Running desktop windows-x64", "Running rerun"])
        # A step that failed beside proofs that all passed is not kept as a failure for ever.
        kept = {}
        self.conclude({"proofs": {"status": "FAIL", "proofs": {"x11": "PASS"}, "complete": True}}, kept=kept)
        self.assertEqual(self.conclude({}, kept=kept)[0], 0)

    def test_a_known_failure_of_main_does_not_run_again_but_a_new_one_does(self):
        clock = [1e9]
        with tempfile.TemporaryDirectory() as temporary:
            known = check.Known(Path(temporary, "known.json"), lambda base, other: base >= other, lambda: clock[0])
            same = {name: self.proofs_failed("grew by 5156 KiB") for name in ("proofs", "rerun", "base")}

            def report(base="2", **results):
                return self.conclude({**same, **results}, base=base, known=known)[1]

            self.assertIn("Running base", report())
            again = report(proofs=self.proofs_failed("grew by 5288 KiB"))
            self.assertNotIn("Running rerun", again)
            self.assertIn("\nOnly base failures: x11", again)
            # Other words, or a base from before main had it.
            self.assertIn("Running rerun", report(proofs=self.proofs_failed("no window")))
            self.assertIn("Running rerun", report(base="1"))
            report()
            clock[0] += check.KNOWN_S + 1
            self.assertIn("Running rerun", report())
            report(proofs={"status": "PASS", "proofs": {"x11": "PASS"}})
            self.assertIn("Running rerun", report())

    def github(self, runs, jobs, **answers):
        """What github.results finds, and what is said, when GitHub has `runs` and `jobs` by workflow."""
        specs, _ = check.plan(*self.workflows())
        said, clock = [], [0]
        ids = {"desktop.yml": 1, "desktop-proofs.yml": 2}

        def api(path):
            for file, number in ids.items():
                if f"/{file}/" in path:
                    return {"workflow_runs": [{"id": number, **run} for run in runs.get(file, [])]}
                if path.startswith(f"actions/runs/{number}/"):
                    return {"jobs": jobs.get(file, [])}
                if path == f"actions/runs/{number}":
                    return {"head_sha": "abc", **runs[file][0]}
            return []

        def sleep(seconds):
            clock[0] += seconds

        log = answers.get("log", "")
        with mock.patch.object(github, "api", api), mock.patch.object(github, "gh", lambda *_: log):
            found = github.results("abc", specs, said.append, sleep, lambda: clock[0])
        return {name: result["status"] for name, result in found.items()}, "\n".join(said)

    @staticmethod
    def ran(name, conclusion="success", status="completed", steps=True):
        return {"id": 1, "name": name, "status": status, "conclusion": conclusion, "html_url": "url",
                "started_at": "2027-01-02T03:00:00Z", "completed_at": "2027-01-02T03:01:00Z",
                "steps": [{"name": "Test", "conclusion": conclusion}] if steps else []}

    def test_github_results_count_only_for_the_commit_itself(self):
        done = {"event": "push", "status": "completed", "conclusion": "success"}
        platforms = [self.ran(name) for name in check.MACHINES]
        proofs = [self.ran("build"), *(self.ran(f"prove {part}") for part in range(6))]
        log = "\ufeff2027-01-02T03:00:00.1234567Z PASS x11 (3 s)\n2027-01-02T03:00:01Z 1 passed, 0 failed, 0 skipped\n"
        jobs = {"desktop.yml": platforms, "desktop-proofs.yml": proofs}
        every = dict.fromkeys([*check.MACHINES, "proofs"], "PASS")
        self.assertEqual(self.github({name: [done] for name in jobs}, jobs, log=log)[0], every)
        # A green job whose proofs did not run.
        self.assertEqual(self.github({name: [done] for name in jobs}, jobs)[0]["proofs"], "NOT RUN")
        merged = {**done, "event": "pull_request"}
        self.assertEqual(self.github({name: [merged] for name in jobs}, jobs, log=log)[0], {})
        moved = {**done, "head_sha": "def"}
        self.assertEqual(self.github({name: [moved] for name in jobs}, jobs, log=log)[0], {})

    def test_only_a_mac_job_that_github_leaves_queued_runs_here(self):
        going = {"event": "push", "status": "in_progress", "conclusion": None}
        jobs = [self.ran("linux-x64"), self.ran("windows-x64", "failure"),
                self.ran("macos-arm64", None, "queued", False)]
        found, said = self.github({"desktop.yml": [going]}, {"desktop.yml": jobs})
        self.assertEqual(found, {"linux-x64": "PASS", "windows-x64": "FAIL"})
        self.assertIn("GitHub has no Mac", said)
        # GitHub fails a job that got no machine.
        over = {**going, "status": "completed", "conclusion": "failure"}
        jobs[2] = self.ran("macos-arm64", "failure", steps=False)
        self.assertNotIn("macos-arm64", self.github({"desktop.yml": [over]}, {"desktop.yml": jobs})[0])

    def test_a_lost_connection_is_tried_again_and_a_commit_is_required(self):
        codes = [255, 255, 0]
        with mock.patch.object(check, "on_check_host", lambda *_: subprocess.CompletedProcess([], codes.pop(0))):
            self.assertEqual(check.submit("title", sleep=lambda _: None).returncode, 0)
        self.assertEqual(codes, [])
        run = subprocess.run([ROOT / "scripts/desktop-check.sh"], check=False, capture_output=True, text=True)
        self.assertEqual(run.returncode, 2)
        self.assertIn("COMMIT", run.stderr)

    def verdict(self, *entries, code=0, expected=("build",), proofs=False):
        log = job.Log(io.StringIO())
        for entry in entries:
            log.line(json.dumps(entry))
        return log.verdict(code, expected, proofs)["status"]

    def test_a_job_that_act_did_not_run_to_its_end_is_not_a_pass(self):
        done = {"jobID": "build", "jobResult": "success"}

        def said(text):
            return {"jobID": "build", "raw_output": True, "msg": text}

        self.assertEqual(self.verdict(done), "PASS")
        # act exits 0 when it skips a job, as for a runner that it does not know.
        self.assertEqual(self.verdict(), "NOT RUN")
        self.assertEqual(self.verdict(done, code=1), "NOT RUN")
        self.assertEqual(self.verdict(done, expected=("build", "prove")), "NOT RUN")
        self.assertEqual(self.verdict({"jobID": "build", "stepResult": "failure", "step": "Test"}, code=1), "FAIL")
        passed = said("1 passed, 0 failed, 0 skipped")
        self.assertEqual(self.verdict(done, passed, proofs=True), "PASS")
        self.assertEqual(self.verdict(done, proofs=True), "NOT RUN")
        self.assertEqual(self.verdict(done, said("SKIP draws_on: this machine has no bun"), passed, proofs=True),
                         "NOT RUN")
        # Each part of the matrix says its own count, and a part that said none did not run.
        self.assertEqual(self.verdict(done, passed, passed, proofs=2), "PASS")
        self.assertEqual(self.verdict(done, passed, proofs=2), "NOT RUN")


class UpstreamPrTests(unittest.TestCase):
    def open_pr(self, state, changed="clients/desktop/src/main.rs", pushed="abc", body=None):
        with tempfile.TemporaryDirectory() as temporary:
            home = Path(temporary).resolve()
            write_program(
                home / "bin/git",
                f"""#!/bin/sh
case $1 in
rev-parse) echo abc ;;
branch) echo topic ;;
diff) echo {changed} ;;
ls-remote) printf '%s\\tref\\n' {pushed} ;;
esac
""",
            )
            write_program(home / "bin/gh", f'#!/bin/sh\n[ $1 = api ] && echo {state} || echo "$@" > {home}/opened\n')
            arguments = ["--title", "t"]
            if body is not None:
                (home / "body").write_text(body)
                arguments = ["--base-failures", "body", *arguments]
            run = subprocess.run(
                [ROOT / "scripts/upstream-pr.sh", *arguments],
                check=False,
                cwd=home,
                env={**os.environ, "PATH": f"{home}/bin:{os.environ['PATH']}"},
                capture_output=True,
                text=True,
            )
            opened = (home / "opened").read_text().strip() if (home / "opened").exists() else None
            self.assertEqual(run.returncode == 0, opened is not None, run.stderr)
            return opened

    def test_a_desktop_change_opens_only_after_its_check_passed_on_the_pushed_head(self):
        command = "pr create -R twaldin/easl --title t --head afowic:topic"
        self.assertEqual(self.open_pr("'success Every job ran and passed'"), command)
        for state in ("'failure A job failed'", "error", "pending", ""):
            self.assertIsNone(self.open_pr(state), state)
        self.assertIsNone(self.open_pr("'success Every job ran and passed'", pushed="old"))
        self.assertEqual(self.open_pr("", changed=""), command)

    def test_failures_of_the_base_are_accepted_only_when_asked_and_named(self):
        state, body = "failure Only base failures: install x11:terminal", "`install` and `x11:terminal` fail on main."
        self.assertIsNone(self.open_pr(f"'{state}'"))
        self.assertIsNone(self.open_pr(f"'{state}'", body="`install` fails on main."))
        self.assertIsNone(self.open_pr("'failure A job failed'", body=body))
        self.assertIsNone(self.open_pr("'error A job did not run'", body=body))
        self.assertIsNotNone(self.open_pr(f"'{state}'", body=body))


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
