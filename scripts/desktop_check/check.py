"""Easl Desktop's CI jobs for a pushed commit, on the user's own machines. See scripts/desktop-check.sh.

The workflows are the commit's own. This decides which jobs there are, sends each to its machine as a Hearth job
(job.py does the rest there), one at a time, and reports them. A job without a result is NOT RUN, never a pass.
"""

import argparse
import base64
import io
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tarfile
import time
from pathlib import Path

sys.dont_write_bytecode = True

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
from job import ACTIONS  # noqa: E402

REPO = "afowic/easl"
URL = f"https://github.com/{REPO}.git"
UPSTREAM = "https://github.com/twaldin/easl.git"
STATUS = "desktop-local"
# How many proofs run at once. GitHub runs six parts side by side, on six machines, with one proof at a time each.
PROOF_JOBS = os.environ.get("EASL_PROOF_JOBS", "2")
# GitHub's runner of each platform in desktop.yml, and the machine that stands in for it here.
MACHINES = {"linux-x64": "linux", "macos-arm64": "mac", "windows-x64": "windows"}
HOSTS = {"linux": "ubuntuserver", "mac": "macbook-pro-m5", "windows": "quan-pc"}
WINDOWS_HOST = os.environ.get("EASL_WINDOWS_HOST", "quan-pc")
MAC_HOST = os.environ.get("EASL_MAC_HOST", "quans-macbook-pro-m5")
PYTHON_ON_MAC = "/opt/homebrew/bin/python3"


def git(*args, check=True):
    return subprocess.run(["git", "-C", str(ROOT), *args], check=check, capture_output=True, text=True).stdout.strip()


# ---- which jobs the commit's workflows have


def plan(desktop, proofs):
    """The jobs of the two workflows' texts (None for one the commit does not have), and what cannot run here."""
    jobs, problems = [], []

    def workflow(text, file, known):
        if text is None:
            problems.append((file, "the commit has no such workflow"))
            return False
        if unknown := sorted(set(re.findall(r"^\s*(?:- )?uses: *([^\s#]+)", text, re.M)) - ACTIONS.keys()):
            problems.append((file, f"no local stand-in for {', '.join(unknown)}: add it to scripts/desktop_check/job.py"))
            return False
        body = re.split(r"^jobs:\s*$", text, maxsplit=1, flags=re.M)
        found = set(re.findall(r"^  ([\w-]+):\s*$", body[-1], re.M)) if len(body) == 2 else set()
        for name in sorted(found - known):
            problems.append((f"{file} job {name}", "a job that scripts/desktop_check/check.py does not know"))
        for name in sorted(known - found):
            problems.append((f"{file} job {name}", "not in the workflow any more"))
        return known <= found

    if workflow(desktop, "desktop.yml", {"build"}):
        platforms = re.findall(r"^\s*- platform: *(\S+)\s*\n\s*runner: *(\S+)", desktop, re.M)
        if not platforms:
            problems.append(("desktop.yml", "found no platforms in its matrix"))
        for name, runner in platforms:
            if name not in MACHINES:
                problems.append((f"desktop {name}", "no machine here stands in for it"))
                continue
            jobs.append({"id": name, "name": f"desktop {name}", "machine": MACHINES[name], "workflow": "desktop.yml",
                         "event": "pull_request", "job": "build", "matrix": {"platform": name}, "runners": [runner],
                         "expects": ["build"], "proofs": False})
    if workflow(proofs, "desktop-proofs.yml", {"build", "prove"}):
        parts = re.search(r"^\s*part: *\[([\d, ]+)\]", proofs, re.M)
        runners = sorted(set(re.findall(r"^\s*runs-on: *(\S+)", proofs, re.M)))
        if not parts or not all(runner.startswith("ubuntu-") for runner in runners):
            problems.append(("desktop-proofs.yml", "its parts or runners are not ones this can run"))
        else:
            # One run of act for all parts: the viewer is built once, as on GitHub.
            found = [part.strip() for part in parts[1].split(",")]
            jobs.append({"id": "proofs", "name": "proofs", "machine": "linux", "workflow": "desktop-proofs.yml",
                         "event": "workflow_dispatch", "job": "prove", "runners": runners,
                         "expects": ["build", "prove"], "proofs": len(found), "part": found[0], "jobs": PROOF_JOBS})
    # In the order that shows a broken build soonest.
    order = ["linux-x64", "portable", "macos-arm64", "windows-x64"]
    return sorted(jobs, key=lambda job: order.index(job["id"]) if job["id"] in order else len(order)), problems


# ---- one job, on its machine


def on_check_host(script, *args):
    return subprocess.run([ROOT / "scripts/on-check-host.sh", *args], input=script, check=False, capture_output=True,
                          text=True, errors="replace")


# Submits one Hearth job, waits for it and prints what it printed. $1 title, $2 machine, $3 command.
SUBMIT = """
set -euo pipefail
export PATH=$HOME/.local/bin:$PATH
backend=()
if [[ $2 == macbook-pro-m5 ]]; then backend=(--backend Metal); fi
hearth submit-shell --project easl-ci --title "$1" --pin "$2" "${backend[@]}" --cmd "$3" > /dev/null
job='{}'
for ((i = 0; i < 1440; i++)); do
  sleep 5
  job=$(curl -fsS --max-time 15 http://127.0.0.1:8787/api/jobs | jq -c --arg t "$1" 'first(.jobs[] | select(.title == $t))') || continue
  if jq -e '.status | IN("verified", "failed", "cancelled")' <<< "$job" > /dev/null; then break; fi
done
log=$(jq -r '.artifact_path // empty' <<< "$job")
if [[ -s $log ]]; then cat "$log"; else jq -r '"Hearth job \\(.status): \\(.log_tail) \\(.error_message)"' <<< "$job"; fi
"""


def windows(command):
    return subprocess.run(["ssh", "-o", "BatchMode=yes", WINDOWS_HOST, command], check=True, capture_output=True,
                          text=True, timeout=60).stdout.split()


def hearth_command(spec, runner):
    """The command that a Hearth job runs on the job's machine: it puts job.py there, runs it and removes it."""
    encoded = base64.b64encode(json.dumps(spec).encode()).decode()
    files = [HERE / "job.py", HERE / "Dockerfile"]
    if spec["machine"] == "windows":
        home, python = windows("Write-Output $HOME; (Get-Command python).Source")
        folder = f"{home}\\easl-ci\\desktop\\{runner}"
        windows(f"New-Item -ItemType Directory -Force '{folder}' | Out-Null")
        subprocess.run(["scp", "-q", "-o", "BatchMode=yes", *files, f"{WINDOWS_HOST}:easl-ci/desktop/{runner}/"],
                       check=True, timeout=120)
        return f'"{python}" "{folder}\\job.py" run {encoded}'
    archive = io.BytesIO()
    with tarfile.open(fileobj=archive, mode="w:gz") as tar:
        for file in files:
            tar.add(file, file.name)
    blob = base64.b64encode(archive.getvalue()).decode()
    python = PYTHON_ON_MAC if spec["machine"] == "mac" else "python3"
    command = (f'd="$HOME/easl-ci/desktop/{runner}"; mkdir -p "$d" && echo {blob} | base64 -d | tar -xzf - -C "$d" && '
               f'{python} "$d/job.py" run {encoded}; s=$?; rm -rf "$d"; exit $s')
    if spec["machine"] == "mac":
        # The lock that mac-check.sh holds, so that the two do not build at once.
        return f"/usr/bin/lockf -k /tmp/easl-mac-check.lock /usr/bin/caffeinate -i /bin/bash -c {shlex.quote(command)}"
    return command


def result_of(output):
    """The result in what a job printed. Without one the job did not run."""
    for line in reversed(output.splitlines()):
        if line.startswith("RESULT "):
            return json.loads(line.removeprefix("RESULT "))
    return {"status": "NOT RUN", "reason": " ".join(output.split())[-400:] or "no output"}


def fetch_log(machine, path, into):
    """Copies a job's log here. Returns where it is."""
    try:
        if machine == "linux":
            run = on_check_host('cat "$1"', path)
            if run.returncode:
                return f"{HOSTS[machine]}:{path}"
            into.write_text(run.stdout)
        elif machine == "mac" and Path(path).is_file():
            shutil.copy(path, into)
        else:
            host = WINDOWS_HOST if machine == "windows" else MAC_HOST
            subprocess.run(["scp", "-q", "-o", "BatchMode=yes", f"{host}:{path.replace(chr(92), '/')}", into],
                           check=True, capture_output=True, timeout=300)
    except (OSError, subprocess.SubprocessError):
        return f"{HOSTS[machine]}:{path}"
    return str(into)


def execute_on_machines(spec, results):
    log = results / f"{spec['id']}.log"
    if spec["id"] == "portable":
        run = subprocess.run([ROOT / "scripts/hearth-check.sh", spec["sha"]], check=False, capture_output=True,
                             text=True, errors="replace")
        log.write_text(run.stdout + run.stderr)
        status = {0: "PASS", 75: "NOT RUN"}.get(run.returncode, "FAIL")
        return {"status": status, "reason": "" if status == "PASS" else f"hearth-check.sh exited {run.returncode}",
                "failed": re.findall(r"^FAIL (\S+)", run.stdout, re.M), "log": str(log)}
    try:
        command = hearth_command(spec, f"runner-{spec['run']}")
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        return {"status": "NOT RUN", "reason": f"cannot reach {HOSTS[spec['machine']]}: {error}"[:400]}
    title = f"easl desktop {spec['sha'][:8]} {spec['id']} {spec['run']}"
    run = on_check_host(SUBMIT, title, HOSTS[spec["machine"]], command)
    result = result_of(run.stdout + run.stderr)
    if "log" in result:
        result["log"] = fetch_log(spec["machine"], result["log"], log)
    return result


# ---- all of them, and what they say


def rerun(jobs, results, execute, base):
    """Runs the failed proofs once more, on the commit and on its merge base, and says beside each what came of it."""
    failed = {name: result for job, result in zip(jobs, results) if job["proofs"]
              for name, status in result.get("proofs", {}).items() if status == "FAIL"}
    if not failed:
        return
    spec = next(job for job in jobs if job["proofs"])
    # Named proofs run in one part, and one at a time, so that nothing beside them can make them fail.
    spec = {**spec, "matrix": {"part": spec["part"]}, "proofs": 1, "jobs": None}
    again = execute({**spec, "id": "rerun", "name": "rerun", "only": sorted(failed)}).get("proofs", {})
    on_base, base_lines, new, names = {}, [], set(), sorted(failed)
    while base and names:
        run = execute({**spec, "id": "base", "name": "base", "sha": base, "only": names})
        on_base, base_lines = run.get("proofs", {}), run.get("failed", [])
        # A proof that the change adds is not at the base.
        unknown = set(run.get("unknown", [])) & set(names)
        if not unknown:
            break
        new |= unknown
        names = sorted(set(names) - unknown)
    for name, result in failed.items():
        first = {"PASS": "passed on rerun", "FAIL": "failed again on rerun"}.get(again.get(name), "rerun did not run")
        second = ("new in this change" if name in new else
                  {"PASS": "passes on base", "FAIL": "fails on base too"}.get(on_base.get(name), "not run on base"))
        # A failure at the base with other words may have another cause, and then the change's own is new.
        there = {re.sub(r"\d+", "", line) for line in base_lines if line.startswith(f"{name}: ")}
        if second == "fails on base too" and there:
            other = "fails on base too, with another message"
            result["failed"] = [
                f"{line}  [{first}; {second if re.sub(r'[0-9]+', '', line) in there else other}]"
                if line.startswith(f"{name}: ") else line for line in result["failed"]]
        else:
            result["failed"] = [f"{line}  [{first}; {second}]" if line.startswith(f"{name}: ") else line
                                for line in result["failed"]]


ON_BASE_TOO = "[failed again on rerun; fails on base too]"


def base_failures(jobs, results):
    """The proofs that failed, if nothing failed but proofs that fail every time, and at the merge base with the same
    message. Otherwise none."""
    names = set()
    for job, result in zip(jobs, results):
        if result["status"] != "FAIL":
            continue
        proofs = {name for name, status in result.get("proofs", {}).items() if status == "FAIL"}
        lines = result.get("failed", [])
        excused = {name for name in proofs for line in lines if line.startswith(f"{name}: ")}
        if not proofs or excused != proofs or not all(line.endswith(ON_BASE_TOO) for line in lines):
            return []
        names |= proofs
    return sorted(names)


def conclude(jobs, problems, execute, only=(), base=None, say=print):
    """Runs the jobs, one at a time. Returns the exit code and what the commit status says: 0 only if every job ran
    and passed, 1 if one failed, 75 if one did not run."""
    results = []
    for job in jobs:
        if only and not any(job["id"] == name or job["id"].startswith(f"{name}-") for name in only):
            results.append({"status": "NOT RUN", "reason": "not chosen with --only"})
            continue
        say(f"Running {job['name']} on {HOSTS[job['machine']]}...")
        results.append(execute(job))
        say(f"  {results[-1]['status']} {results[-1].get('reason', '')}")
    rerun(jobs, results, execute, base)
    say("")
    for job, result in zip(jobs, results):
        seconds = f"{result['seconds']} s" if "seconds" in result else "-"
        say(f"{result['status']:<8} {job['name']:<22} {seconds:>7}  {result.get('log', '')}".rstrip())
        if result["status"] != "PASS" and result.get("reason"):
            say(f"         {result['reason']}")
        for line in [*result.get("failed", []), *(f"skipped {line}" for line in result.get("skipped", []))]:
            say(f"         {line}")
    for name, reason in problems:
        say(f"{'NOT RUN':<8} {name:<22} {'-':>7}  {reason}")
    notes = dict.fromkeys(note for result in results for note in result.get("notes", []))
    say("\nSteps that did not run here, as on no machine of GitHub's:")
    for note in notes:
        say(f"  not run: {note}")
    statuses = {result["status"] for result in results} | ({"NOT RUN"} if problems else set())
    if "FAIL" in statuses:
        names = [] if "NOT RUN" in statuses else base_failures(jobs, results)
        # scripts/upstream-pr.sh --base-failures reads these words.
        return 1, f"Only base failures: {' '.join(names)}" if names else "A job failed"
    return (0, "Every job ran and passed") if statuses == {"PASS"} else (75, "A job did not run")


def show(commit, path):
    run = subprocess.run(["git", "-C", str(ROOT), "show", f"{commit}:{path}"], check=False, capture_output=True,
                         text=True)
    return None if run.returncode else run.stdout


def merge_base(sha):
    """The commit that the change starts at, in upstream or in the fork, whichever is closer. For a commit that
    is already in one of them, its parent."""
    found = []
    for url in (UPSTREAM, URL):
        git("fetch", "-q", "--no-tags", url, "main")
        if base := git("merge-base", sha, "FETCH_HEAD", check=False):
            found.append(base)
    if not found:
        return None
    closest = found[0]
    for other in found[1:]:
        if subprocess.run(["git", "-C", str(ROOT), "merge-base", "--is-ancestor", closest, other],
                          check=False).returncode == 0:
            closest = other
    return git("rev-parse", f"{sha}^") if closest == sha else closest


def status(sha, state, description):
    run = subprocess.run(["gh", "api", "-X", "POST", f"repos/{REPO}/statuses/{sha}", "-f", f"context={STATUS}", "-f",
                          f"state={state}", "-f", f"description={description}"], check=False, capture_output=True,
                         text=True)
    if run.returncode:
        print(f"Could not post the status {STATUS}: {run.stderr.strip()}", file=sys.stderr)


def main(argv=None):
    parser = argparse.ArgumentParser(prog="scripts/desktop-check.sh", description=__doc__.split("\n")[0])
    parser.add_argument("revision", nargs="?", default="HEAD", help=f"a commit pushed to {REPO} (default: HEAD)")
    parser.add_argument("--only", action="append", default=[], metavar="JOB",
                        help="only this job: linux-x64, macos-arm64, windows-x64, portable or proofs. "
                             "The others count as not run, and no status is posted")
    args = parser.parse_args(argv)
    sha = git("rev-parse", "--verify", "-q", f"{args.revision}^{{commit}}", check=False)
    if not sha and re.fullmatch(r"[0-9a-f]{40}", args.revision):
        git("fetch", "-q", "--no-tags", URL, args.revision, check=False)
        sha = git("rev-parse", "--verify", "-q", f"{args.revision}^{{commit}}", check=False)
    if not sha:
        print(f"{args.revision} is not a commit here or in {REPO}.", file=sys.stderr)
        return 75
    if subprocess.run(["gh", "api", f"repos/{REPO}/commits/{sha}", "--silent"], check=False,
                      capture_output=True).returncode:
        print(f"{sha} is not in {REPO}, or gh cannot ask. Push it first.", file=sys.stderr)
        return 75
    jobs, problems = plan(show(sha, ".github/workflows/desktop.yml"), show(sha, ".github/workflows/desktop-proofs.yml"))
    if show(sha, "scripts/check-portable.sh") is not None:
        jobs.insert(1, {"id": "portable", "name": "portable", "machine": "linux", "proofs": False})
    run = f"{int(time.time())}-{os.getpid()}"
    for job in jobs:
        job.update(sha=sha, run=run, urls=[URL, UPSTREAM])
    top = Path.home() / "easl-ci/desktop/results"
    results = top / f"{sha[:8]}-{run}"
    results.mkdir(parents=True)
    for old in top.iterdir():
        if old.stat().st_mtime < time.time() - 7 * 86400:
            shutil.rmtree(old, ignore_errors=True)
    if not args.only:
        status(sha, "pending", "Running on the user's machines")
    print(f"Easl Desktop's CI jobs for {sha}, logs in {results}")
    code, text = 75, "The check stopped"
    try:
        code, text = conclude(jobs, problems, lambda job: execute_on_machines(job, results), args.only, merge_base(sha),
                        say=lambda text: print(text, flush=True))
    finally:
        if not args.only:
            status(sha, {0: "success", 1: "failure"}.get(code, "error"), text)
    if show(sha, "scripts/check-portable.sh") is None:
        print("  not run: the fork's portable checks. The commit has no scripts/check-portable.sh")
    print(f"  not run: GitHub tests a pull request merged into its base. These jobs tested {sha[:8]} itself")
    print(f"\n{text}\nExit {code}")
    return code


if __name__ == "__main__":
    sys.exit(main())
