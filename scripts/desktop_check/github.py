"""What GitHub's runners made of a commit's desktop jobs, in the words that job.py uses for the user's machines."""

import io
import json
import re
import subprocess
import time
from datetime import datetime

from job import Log

REPO = "afowic/easl"
# A pull request's run tests it merged into its base. These test the commit itself.
EVENTS = {"push", "workflow_dispatch"}
POLL_S = 20
# GitHub is often out of Macs. After this long in its queue a Mac job runs on the user's Mac.
MAC_QUEUE_S = 600
LIMIT_S = 2 * 3600
LOST_POLLS = 15
STAMP = re.compile(r"^\ufeff?\d{4}-\d\d-\d\dT[\d:.]+Z ")


def gh(*args):
    """What gh says, or None if it fails or hangs."""
    try:
        run = subprocess.run(["gh", *args], check=False, capture_output=True, text=True, errors="replace", timeout=90)
    except subprocess.TimeoutExpired:
        return None
    return None if run.returncode else run.stdout


def api(path):
    said = gh("api", f"repos/{REPO}/{path}")
    return None if said is None else json.loads(said)


def find_run(sha, workflow):
    """The commit's run of `workflow` that says the most: one that passed, else one that goes on, else one that failed."""
    found = api(f"actions/workflows/{workflow}/runs?head_sha={sha}&per_page=50") or {}

    def rank(run):
        if run["status"] != "completed":
            return 1
        return {"success": 0, "failure": 2}.get(run["conclusion"], 3)

    runs = [run for run in found.get("workflow_runs", []) if run["event"] in EVENTS and rank(run) < 3]
    return min(runs, key=rank)["id"] if runs else None


def start_run(sha, workflow):
    """Starts `workflow` on a branch of the fork that is at the commit. None if GitHub cannot."""
    for ref in api("git/matching-refs/heads/") or []:
        if ref["object"]["sha"] == sha:
            said = gh("workflow", "run", workflow, "-R", REPO, "--ref", ref["ref"].removeprefix("refs/heads/")) or ""
            if match := re.search(r"/actions/runs/(\d+)", said):
                return int(match[1])
    return None


def log_of(job):
    for _ in range(3):
        text = gh("api", "--allow-escape-sequences", f"repos/{REPO}/actions/jobs/{job['id']}/logs")
        if text is not None:
            return text
        time.sleep(5)
    return None


def result_of(spec, jobs, read=log_of):
    """The result of `spec` in a run's finished jobs, or None if they do not have one: GitHub cancelled a job, or had
    no machine for it."""
    if spec["proofs"]:
        mine = [job for job in jobs if job["name"] == "build" or job["name"].startswith("prove ")]
        if len(mine) != spec["proofs"] + 1 and not any(
                job["name"] == "build" and job["conclusion"] == "failure" for job in mine):
            return None
    else:
        mine = [job for job in jobs if job["name"] == spec["id"]]
    failed = [job for job in mine if job["conclusion"] == "failure"]
    if not mine or any(job["conclusion"] != "success" and not (job in failed and job["steps"]) for job in mine
                       if not (spec["proofs"] and job["conclusion"] == "skipped" and failed)):
        return None
    log = Log(io.StringIO())
    for job in mine:
        kind = "prove" if job["name"].startswith("prove ") else "build"
        log.jobs[kind] = log.jobs.get(kind, True) and job["conclusion"] == "success"
        log.steps += [f"{job['name']}: {step['name']}" for step in job["steps"] if step["conclusion"] == "failure"]
        if job in failed or kind == "prove" and job["steps"]:
            text = read(job)
            if text is None:
                return None
            for line in text.splitlines():
                log.line(json.dumps({"raw_output": True, "msg": STAMP.sub("", line)}))

    def at(key, pick):
        return pick(datetime.fromisoformat(job[key]) for job in mine if job[key])

    return {**log.verdict(0, spec["expects"], spec["proofs"]), "log": (failed or mine)[0]["html_url"],
            "seconds": int((at("completed_at", max) - at("started_at", min)).total_seconds())}


def results(sha, specs, say=print, sleep=time.sleep, now=time.monotonic):
    """GitHub's results for the jobs `specs` by id, from a run that there is or that this starts. A job that is not in
    them has to run here."""
    runs, found = {}, {}
    for workflow in dict.fromkeys(spec["workflow"] for spec in specs):
        if run := find_run(sha, workflow) or start_run(sha, workflow):
            runs[workflow] = run
            say(f"GitHub runs {workflow}: https://github.com/{REPO}/actions/runs/{run}")
        else:
            say(f"GitHub cannot run {workflow}: no branch of {REPO} is at the commit, or gh failed")
    waiting = [spec for spec in specs if spec["workflow"] in runs]
    began, lost = now(), 0
    while waiting and lost < LOST_POLLS and now() - began < LIMIT_S:
        listed = {}
        for workflow in {spec["workflow"] for spec in waiting}:
            run = api(f"actions/runs/{runs[workflow]}")
            jobs = api(f"actions/runs/{runs[workflow]}/jobs?per_page=100")
            if run and run["head_sha"] != sha:
                say(f"  GitHub started {workflow} on another commit: the branch moved")
                waiting = [spec for spec in waiting if spec["workflow"] != workflow]
            elif run and jobs:
                listed[workflow] = run["status"] == "completed", jobs["jobs"]
        lost = 0 if listed or not waiting else lost + 1
        queued = []
        for spec in list(waiting):
            if spec["workflow"] not in listed:
                continue
            over, jobs = listed[spec["workflow"]]
            own = [job for job in jobs if spec["proofs"] or job["name"] == spec["id"]]
            if over or not spec["proofs"] and own and own[0]["status"] == "completed":
                waiting.remove(spec)
                if result := result_of(spec, jobs):
                    found[spec["id"]] = result
                    say(f"  {result['status']} {spec['name']} on GitHub {result['reason']}".rstrip())
                else:
                    say(f"  GitHub has no result for {spec['name']}")
            elif spec["machine"] == "mac" and own and own[0]["status"] == "queued":
                queued.append(spec)
        if waiting and waiting == queued and now() - began >= MAC_QUEUE_S:
            say("  GitHub has no Mac")
            break
        if waiting:
            sleep(POLL_S)
    return found
