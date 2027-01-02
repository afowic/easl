"""One job of a commit's desktop workflows, on the machine that stands in for its GitHub runner.

`job.py run SPEC` (base64 JSON, from check.py) runs the job with nektos/act in self-hosted mode: directly on a
Mac or Windows, and in a container on Linux. The steps, their conditions, shells and expressions are the
commit's own. Only the actions it `uses:` are stand-ins, written here. The last line is `RESULT {json}`.
"""

import base64
import hashlib
import json
import os
import platform
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import tarfile
import threading
import time
import urllib.request
import zipfile
from pathlib import Path

sys.dont_write_bytecode = True

HERE = Path(__file__).resolve().parent
ROOT = Path.home() / "easl-ci" / "desktop"
WINDOWS = os.name == "nt"
# Hearth ends a job after an hour, and the container of a job that it ended would live on.
LIMIT_S = 3400

ACT = "https://github.com/nektos/act/releases/download/v0.2.99/act_{}"
ACT_PINS = {
    "Linux": ("Linux_x86_64.tar.gz", "244abf6b011257ae959be907d618a8243863991020190c9107e151b545e32cdd"),
    "Darwin": ("Darwin_arm64.tar.gz", "53e650238211e6af86458c252e896dac30497eb16fecf08dd7fef4d9ce6eec5b"),
    "Windows": ("Windows_x86_64.zip", "f65de87205f8a45bf73d8fc63819cab65f60195f1e815a4c472e944af723d6a6"),
}
RUSTUP_INIT_MAC = (
    "https://static.rust-lang.org/rustup/archive/1.29.3/aarch64-apple-darwin/rustup-init",
    "63752a1919a3a4793173ec70f8f212621a7ce38ba6a246095984482f4de20f9f",
)
# GitHub's windows-2025 image has this one.
PWSH = (
    "https://github.com/PowerShell/PowerShell/releases/download/v7.6.11/PowerShell-7.6.11-win-x64.zip",
    "6be9b24d7675e053209e4c7a388f01524d95c8eb083523b45ee40523d91a463a",
)
BUN_PINS = {
    "1.4.3": "3e730528d89775f03f87f05c06787c4df4099d0a37f3f252e7b829cb23816e18",
    "1.5.0": "a88270d43012c3dd0bf41f1977af753851c383b179c889ae1dba822c43533b8e",
}
BUN_DEFAULT = "1.5.0"

# The stand-ins for the actions. An action that is not here makes check.py report its job as not run.
ACTIONS = {
    "actions/checkout@v5": ["ref", "persist-credentials"],
    "Swatinem/rust-cache@v2": ["workspaces"],
    "actions/setup-go@v6": ["go-version-file", "cache-dependency-path"],
    "oven-sh/setup-bun@v2": ["bun-version"],
    "actions/upload-artifact@v6": ["name", "path", "compression-level", "if-no-files-found", "retention-days"],
    "actions/download-artifact@v7": ["name", "path"],
}


def say(text):
    print(text, flush=True)


def fetch(url, sha256, path):
    """The file at `url`, kept at `path`, and only if its checksum is `sha256`."""
    if not path.exists() or hashlib.sha256(path.read_bytes()).hexdigest() != sha256:
        path.parent.mkdir(parents=True, exist_ok=True)
        part = path.with_name(path.name + ".part")
        with urllib.request.urlopen(url, timeout=60) as response, part.open("wb") as file:
            shutil.copyfileobj(response, file)
        if (got := hashlib.sha256(part.read_bytes()).hexdigest()) != sha256:
            raise SystemExit(f"{url} has checksum {got}, not {sha256}")
        part.replace(path)
    return path


def unpack(archive, into):
    """Unpacks an archive once, whole or not at all."""
    if not into.is_dir():
        part = into.with_name(into.name + ".part")
        remove(part)
        if archive.name.endswith(".zip"):
            with zipfile.ZipFile(archive) as file:
                for member in file.infolist():
                    extracted = Path(file.extract(member, part))
                    if mode := member.external_attr >> 16:
                        extracted.chmod(stat.S_IMODE(mode))
        else:
            with tarfile.open(archive) as file:
                file.extractall(part)
        part.replace(into)
    return into


def remove(path):
    def writable(function, name, _error):
        os.chmod(name, stat.S_IWRITE | stat.S_IREAD | stat.S_IEXEC)
        function(name)

    if path.exists():
        shutil.rmtree(path, **({"onexc": writable} if sys.version_info >= (3, 12) else {"onerror": writable}))


# ---- the stand-ins for the actions, each a step of the job


def inputs():
    return json.loads(os.environ["EASL_INPUTS"])


def add_line(variable, line):
    with open(os.environ[variable], "a", encoding="utf-8") as file:
        file.write(line + "\n")


def not_run(what):
    say(f"EASL-NOT-RUN {what}")


def action_checkout():
    # Like actions/checkout, but of the copy that job.py checked out.
    shutil.copytree(os.environ["EASL_SRC"], os.environ["GITHUB_WORKSPACE"], symlinks=True, dirs_exist_ok=True)


def action_rust_cache():
    """In place of GitHub's cache, `target` is a folder that stays between runs."""
    kept = Path(os.environ["EASL_CACHE"]) / "target"
    kept.mkdir(parents=True, exist_ok=True)
    for workspace in inputs()["workspaces"].split() or ["."]:
        target = Path(os.environ["GITHUB_WORKSPACE"], workspace, "target")
        if WINDOWS:
            import _winapi

            _winapi.CreateJunction(str(kept), str(target))
        else:
            target.symlink_to(kept, target_is_directory=True)
    not_run("Swatinem/rust-cache: GitHub's cache. A local target folder stands in")


def go_release(version):
    with urllib.request.urlopen("https://go.dev/dl/?mode=json&include=all", timeout=60) as response:
        releases = json.load(response)
    system = {"Linux": "linux", "Darwin": "darwin", "Windows": "windows"}[platform.system()]
    arch = "arm64" if platform.machine().lower() in ("arm64", "aarch64") else "amd64"
    for release in releases:
        if release["version"] == f"go{version}" or (version.count(".") == 1 and release["stable"]
                                                    and release["version"].startswith(f"go{version}.")):
            for file in release["files"]:
                if (file["os"], file["arch"], file["kind"]) == (system, arch, "archive"):
                    return release["version"], file
    raise SystemExit(f"go.dev has no Go {version} for {system}/{arch}")


def action_setup_go():
    file = Path(os.environ["GITHUB_WORKSPACE"], inputs()["go-version-file"])
    version = re.search(r"^go (\S+)", file.read_text(), re.M).group(1)
    cache = Path(os.environ["EASL_CACHE"])
    home = cache / f"go-{version}"
    if not home.is_dir():
        name, archive = go_release(version)
        downloaded = fetch(f"https://go.dev/dl/{archive['filename']}", archive["sha256"], cache / archive["filename"])
        unpack(downloaded, home)
        downloaded.unlink()
    add_line("GITHUB_PATH", str(home / "go" / "bin"))
    for name, value in (("GOTOOLCHAIN", "local"), ("GOCACHE", cache / "go-build"), ("GOMODCACHE", cache / "go-mod"),
                        ("GOFLAGS", "-modcacherw")):
        add_line("GITHUB_ENV", f"{name}={value}")


def action_setup_bun():
    version = inputs()["bun-version"]
    if not version:
        version = BUN_DEFAULT
        say(f"The workflow names no Bun version. GitHub takes the latest one, this takes {version}.")
    if version not in BUN_PINS:
        raise SystemExit(f"No checksum for Bun {version}: add it to BUN_PINS in scripts/desktop_check/job.py")
    cache = Path(os.environ["EASL_CACHE"])
    url = f"https://github.com/oven-sh/bun/releases/download/bun-v{version}/bun-linux-x64.zip"
    home = unpack(fetch(url, BUN_PINS[version], cache / f"bun-{version}.zip"), cache / f"bun-{version}")
    add_line("GITHUB_PATH", str(home / "bun-linux-x64"))


def action_upload_artifact():
    given = inputs()
    source = Path(os.environ["GITHUB_WORKSPACE"], given["path"])
    kept = Path(os.environ["EASL_ARTIFACTS"], given["name"])
    not_run(f"actions/upload-artifact {given['name']}: nothing is uploaded to GitHub")
    if not source.exists():
        say(f"No files at {source}")
        raise SystemExit(given["if-no-files-found"] == "error")
    kept.mkdir(parents=True, exist_ok=True)
    if source.is_dir():
        shutil.copytree(source, kept, symlinks=True, dirs_exist_ok=True)
    else:
        shutil.copy2(source, kept)


def action_download_artifact():
    given = inputs()
    into = Path(os.environ["GITHUB_WORKSPACE"], given["path"] or ".")
    shutil.copytree(Path(os.environ["EASL_ARTIFACTS"], given["name"]), into, symlinks=True, dirs_exist_ok=True)


def write_actions(folder):
    """The stand-ins as composite actions, and act's arguments that put them in place of the real ones."""
    arguments = []
    for uses, names in ACTIONS.items():
        name = uses.split("/")[1].split("@")[0]
        given = ", ".join(f"{json.dumps(key)}: ${{{{ toJSON(inputs['{key}']) }}}}" for key in names)
        action = folder / name / "action.yml"
        action.parent.mkdir(parents=True)
        lines = ["inputs:", *(f"  {key}: {{required: false, default: ''}}" for key in names), "runs:",
                 "  using: composite", "  steps:", f"    - run: '\"$EASL_PYTHON\" \"$EASL_JOB\" action {name}'",
                 "      shell: bash", "      env:", "        EASL_INPUTS: |", f"          {{{given}}}", ""]
        action.write_text("\n".join(lines))
        arguments += ["--local-repository", f"{uses}={action.parent}"]
    return arguments


# ---- act, and what its log says


PROOF = re.compile(r"^(PASS|FAIL) (\S+) \([^)]*\)(?:: (.*))?")
SKIP = re.compile(r"^SKIP ([\w:-]+)(?:, a part)?: (.*)")
TEST = (re.compile(r"^test (\S+) \.\.\. FAILED"), re.compile(r"^\s*--- FAIL: (\S+)"))


class Log:
    """act's JSON lines: the full text goes to `file`, and what decides the verdict is kept."""

    def __init__(self, file):
        self.file = file
        self.jobs, self.steps, self.failed, self.skipped, self.notes = {}, [], [], [], []
        self.proofs, self.summaries, self.errors, self.unknown = {}, [], [], []
        self.began = time.monotonic()

    def line(self, raw):
        try:
            entry = json.loads(raw)
            message = str(entry.get("msg", "")).rstrip("\n")
        except (ValueError, AttributeError):
            entry, message = {}, raw.rstrip("\n")
        job = entry.get("jobID", "")
        name = f"{job} {'/'.join(map(str, entry.get('matrix', {}).values()))}".strip()
        self.file.write(f"{time.monotonic() - self.began:7.1f} " + (f"[{name}] {message}\n" if job else message + "\n"))
        if result := entry.get("jobResult"):
            self.jobs[job] = self.jobs.get(job, True) and result == "success"
        if entry.get("stepResult") == "failure" and entry.get("step"):
            self.steps.append(f"{job}: {entry['step'].strip().splitlines()[0]}")
        if not entry.get("raw_output"):
            return
        if message.startswith("EASL-NOT-RUN "):
            self.notes.append(message.removeprefix("EASL-NOT-RUN "))
        elif match := PROOF.match(message):
            self.proofs[match[2]] = match[1]
            if match[1] == "FAIL":
                self.failed.append(f"{match[2]}: {match[3]}")
        elif match := SKIP.match(message):
            self.skipped.append(f"{match[1]}: {match[2]}")
        elif match := re.match(r"^(\d+) passed, (\d+) failed, (\d+) skipped", message):
            self.summaries.append([int(number) for number in match.groups()])
        elif match := re.search(r"error: no such proof: (.*)", message):
            self.unknown = match[1].split(", ")
        elif match := TEST[0].match(message) or TEST[1].match(message):
            self.failed.append(match[1])
        elif re.match(r"^error(\[E\d+\])?: ", message) and len(self.errors) < 5:
            self.errors.append(message)

    def verdict(self, code, expected, proofs):
        """PASS only if act ran every job of `expected` to its end and, for `proofs` parts of proofs, each of them
        ran and none was skipped. `complete`: each proof has a result, so that those that failed are all there is."""
        status, reason = "PASS", ""
        complete = bool(proofs) and len(self.summaries) >= proofs and not self.skipped and (
            sum(failed for _, failed, _ in self.summaries) == list(self.proofs.values()).count("FAIL"))
        if self.steps or False in self.jobs.values():
            status, reason = "FAIL", "failed step " + ", ".join(dict.fromkeys(self.steps))
        elif code != 0 or not set(expected) <= self.jobs.keys():
            missing = sorted(set(expected) - self.jobs.keys())
            status, reason = "NOT RUN", f"act exited {code}, without a result for {', '.join(missing) or 'no job'}"
        elif proofs and (len(self.summaries) < proofs or not all(passed for passed, *_ in self.summaries)):
            status, reason = "NOT RUN", "no proof ran"
        elif proofs and self.skipped:
            status, reason = "NOT RUN", f"{len(self.skipped)} proofs were skipped"
        return {"status": status, "reason": reason, "failed": self.failed or (self.errors if status == "FAIL" else []),
                "skipped": self.skipped, "notes": self.notes, "proofs": self.proofs, "unknown": self.unknown,
                "complete": complete}


def kill(process):
    if process.poll() is not None:
        return
    if WINDOWS:
        subprocess.run(["taskkill", "/T", "/F", "/PID", str(process.pid)], check=False, capture_output=True)
    else:
        os.killpg(process.pid, signal.SIGKILL)


def act(spec, work, log_path, command, env, deadline, on_kill=lambda: None):
    """Runs `command`, which prints act's output, and returns the verdict."""
    late = threading.Event()
    with log_path.open("a", encoding="utf-8", buffering=1) as file:
        log = Log(file)
        process = subprocess.Popen(command, cwd=work, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, encoding="utf-8", errors="replace",
                                   start_new_session=not WINDOWS)

        def stop():
            late.set()
            on_kill()
            kill(process)

        timer = threading.Timer(max(deadline - time.monotonic(), 1), stop)
        timer.start()
        try:
            for line in process.stdout:
                log.line(line)
            code = process.wait()
        finally:
            timer.cancel()
            kill(process)
    result = log.verdict(code, spec["expects"], spec["proofs"])
    if late.is_set():
        result.update(status="NOT RUN", reason=f"stopped after {LIMIT_S} s")
    return result


def act_command(spec, binary, src, work, cache, python, job_py):
    """Run act in `src`, which holds the commit, with its stand-ins and everything it writes under `work`."""
    workflow = f".github/workflows/{spec['workflow']}"
    if spec.get("proofs"):
        # act runs the parts of a matrix side by side in one machine, where their apt-get calls collide and six
        # proofs run at once. GitHub gives each part a machine, so here they take turns.
        text = re.sub(r"^( +)strategy:[ \t]*\n", r"\g<0>\1  max-parallel: 1\n", (src / workflow).read_text(), flags=re.M)
        workflow = work / spec["workflow"]
        workflow.write_text(text)
    command = [str(binary), spec["event"], "--json", "-W", str(workflow), "-j", spec["job"],
               "--concurrent-jobs", "1", "--no-cache-server",
               # Without it act copies the files itself, without .git, and the checkout stand-in does not run.
               "--no-skip-checkout", "--action-cache-path", str(work / "act"),
               *write_actions(work / "actions")]
    for key, value in spec.get("matrix", {}).items():
        command += ["--matrix", f"{key}:{value}"]
    for label in spec["runners"]:
        command += ["-P", f"{label}=-self-hosted"]
    variables = {"EASL_SRC": src, "EASL_CACHE": cache, "EASL_ARTIFACTS": work / "artifacts", "EASL_JOB": job_py,
                 "EASL_PYTHON": python}
    only, jobs = spec.get("only"), spec.get("jobs")
    if only or jobs:
        # Python runs this file at each start, and it changes what the workflow gives prove_all_x11.py.
        (work / "site").mkdir()
        (work / "site" / "sitecustomize.py").write_text(SITE)
        variables.update(PYTHONPATH=work / "site", EASL_ONLY=" ".join(only or ()), EASL_JOBS=jobs or "")
    for name, value in variables.items():
        command += ["--env", f"{name}={value}"]
    return command


SITE = """import os, sys
argv = getattr(sys, "argv", [""])
if argv[0].endswith("prove_all_x11.py"):
    if os.environ["EASL_ONLY"]:
        end = len(argv)
        while end > 2 and not argv[end - 1].startswith("-") and not argv[end - 2].startswith("--"):
            end -= 1
        argv[end:] = os.environ["EASL_ONLY"].split()
    if os.environ["EASL_JOBS"]:
        argv[argv.index("--jobs") + 1] = os.environ["EASL_JOBS"]
"""


def checkout(spec, src, log_path):
    """The commit under test, as actions/checkout leaves it: one commit, detached."""
    src.mkdir()
    with log_path.open("a") as log:
        def git(*args, check=True):
            return subprocess.run(["git", "-C", str(src), *args], check=check, stdout=log, stderr=log).returncode

        git("init", "-q")
        git("config", "core.longpaths", "true")
        if all(git("fetch", "-q", "--depth=1", url, spec["sha"], check=False) for url in spec["urls"]):
            raise SystemExit(f"{spec['sha']} is not at {' or '.join(spec['urls'])}: push it first")
        git("checkout", "-q", "--detach", "FETCH_HEAD")


# ---- each kind of machine


def act_binary(system):
    name, sha256 = ACT_PINS[system]
    archive = fetch(ACT.format(name), sha256, ROOT / "tools" / name)
    folder = unpack(archive, ROOT / "tools" / ("act-" + sha256[:12]))
    return folder / ("act.exe" if system == "Windows" else "act")


def linux(spec, work, log_path, deadline):
    """A container with no way to the host's settings: rootless Podman, in a store of its own."""
    podman = ["podman", "--root", str(ROOT / "podman"), "--runroot", f"/run/user/{os.getuid()}/easl-desktop"]
    image = "localhost/easl-desktop:" + hashlib.sha256((HERE / "Dockerfile").read_bytes()).hexdigest()[:12]
    with log_path.open("a") as log:
        def run(*args, check=True):
            return subprocess.run([*podman, *args], check=check, stdout=log, stderr=log).returncode

        # Any container in this store is left over: this job holds the lock.
        run("rm", "--all", "--force", "--time", "0", check=False)
        if run("image", "exists", image, check=False):
            stale = subprocess.run([*podman, "images", "--quiet", "localhost/easl-desktop"], check=True,
                                   capture_output=True, text=True).stdout.split()
            if stale:
                run("rmi", "--force", *stale, check=False)
            run("build", "--tag", image, str(HERE))
    binary = act_binary("Linux")
    # GitHub's runner has 4 CPUs. Proofs that run side by side get the other threads of those cores too.
    cpus = [0, 1, 2, 3, 6, 7, 8, 9] if int(spec.get("jobs") or 1) > 1 else [0, 1, 2, 3]
    name = "easl-desktop-job"
    command = [
        *podman, "run", "--rm", "--init", "--name", name, "--userns=keep-id:uid=1001,gid=1001",
        # ubuntuserver runs other services. GitHub's runner has 4 CPUs.
        f"--cpus={len(cpus)}", "--memory=6g", "--memory-swap=7g", "--pids-limit=8192", "--shm-size=2g",
        # Podman's filter lets no program name its host, which a proof does in a namespace of its own.
        "--security-opt", "seccomp=unconfined",
        "--volume", f"{work}:/work", "--volume", f"{HERE}:/runner:ro", "--volume", f"{binary.parent}:/act:ro",
        "--volume", "easl-desktop-cache:/cache", "--volume", "easl-desktop-apt:/var/cache/apt",
        "--volume", "easl-desktop-lists:/var/lib/apt/lists", image,
        # With the quota alone, programs see every CPU of the host, start that many threads and then stall on it.
        "taskset", "--cpu-list", ",".join(map(str, cpus)), "python3", "/runner/job.py", "inside", base64.b64encode(json.dumps(spec).encode()).decode(),
    ]
    try:
        return act(spec, work, log_path, command, None, deadline,
                   on_kill=lambda: subprocess.run([*podman, "kill", name], check=False, capture_output=True))
    finally:
        # Files that root made in the container belong to another user id here.
        subprocess.run([*podman, "unshare", "rm", "-rf", str(work / "act")], check=False, capture_output=True)


def inside(spec):
    """In the Linux container: Rust's installer once, then act."""
    cache, work = Path("/cache"), Path("/work")
    for folder in ("cargo", "rustup"):
        (cache / folder).mkdir(exist_ok=True)
    cargo = Path.home() / ".cargo"
    os.environ.update(PATH=f"{cargo}/bin:{os.environ['PATH']}", XDG_CACHE_HOME=str(work / "xdg"))
    if not (cargo / "bin/rustup").exists():
        subprocess.run(["/opt/rustup-init", "-y", "-q", "--no-modify-path", "--profile", "minimal",
                        "--default-toolchain", "stable"], check=True)
    command = act_command(spec, "/act/act", work / "src", work, cache, sys.executable, "/runner/job.py")
    return subprocess.run(command, cwd=work / "src").returncode


def mac(spec, work, log_path, deadline):
    cache = ROOT / "cache"
    cargo = cache / "cargo"
    home, shim = work / "home", work / "bin"
    home.mkdir()
    shim.mkdir()
    # The runner's python3 is a current one, and /usr/bin/python3 is older. Nothing else of Homebrew.
    (shim / "python3").symlink_to(shutil.which("python3", path="/opt/homebrew/bin") or sys.executable)
    env = {"HOME": str(home), "USER": os.environ.get("USER", "runner"), "LANG": "en_US.UTF-8",
           "TMPDIR": tempfile.mkdtemp(prefix="easl-ci-", dir="/tmp"), "CARGO_HOME": str(cargo), "RUSTUP_HOME": str(cache / "rustup"),
           "XDG_CACHE_HOME": str(work / "xdg"),
           "PATH": f"{cargo}/bin:{shim}:/usr/bin:/bin:/usr/sbin:/sbin"}
    if not (cargo / "bin/rustup").exists():
        installer = fetch(*RUSTUP_INIT_MAC, ROOT / "tools" / "rustup-init")
        installer.chmod(0o755)
        with log_path.open("a") as log:
            subprocess.run([installer, "-y", "-q", "--no-modify-path", "--profile", "minimal",
                            "--default-toolchain", "stable"], env=env, check=True, stdout=log, stderr=log)
    command = act_command(spec, act_binary("Darwin"), work / "src", work, cache, sys.executable, Path(__file__))
    try:
        return act(spec, work / "src", log_path, ["/usr/bin/sandbox-exec", "-p", hidden(), *command], env, deadline)
    finally:
        shutil.rmtree(env["TMPDIR"], ignore_errors=True)


def hidden():
    """A sandbox profile that takes the user's boards and terminal sessions out of the job's sight. GitHub's runner
    has none, and tests that find them behave otherwise."""
    temp = subprocess.run(["getconf", "DARWIN_USER_TEMP_DIR"], check=True, capture_output=True, text=True).stdout
    paths = [Path(temp.strip()).resolve() / f"zmx-{os.getuid()}",
             *(Path.home() / name for name in (".easl", ".local/state/easl", "Library/Application Support/Easl"))]
    where = " ".join(f"(subpath {json.dumps(str(path))})" for path in paths)
    # A sandbox cannot run a setuid program, and tests run ps.
    return ('(version 1)(allow default)(allow process-exec (literal "/bin/ps") (with no-sandbox))'
            f"(deny file-read* file-write* {where})(deny network-outbound (remote unix-socket {where}))")


def windows(spec, work, log_path, deadline):
    cache = ROOT / "cache"
    cargo, rustup_home = cache / "cargo", cache / "rustup"
    profile = work / "profile"
    for folder in ("AppData/Roaming", "AppData/Local", "tmp"):
        (profile / folder).mkdir(parents=True)
    pwsh = unpack(fetch(*PWSH, ROOT / "tools" / "pwsh.zip"), ROOT / "tools" / "pwsh-7.6.11")
    rustup = shutil.which("rustup")
    git = Path(shutil.which("git")).parent.parent
    if not (git / "bin" / "bash.exe").exists():
        git = Path(os.environ["ProgramFiles"], "Git")
    system = Path(os.environ["SystemRoot"])
    env = {**os.environ, "CARGO_HOME": str(cargo), "RUSTUP_HOME": str(rustup_home), "USERPROFILE": str(profile),
           "HOME": str(profile), "APPDATA": str(profile / "AppData/Roaming"),
           "LOCALAPPDATA": str(profile / "AppData/Local"), "TEMP": str(profile / "tmp"), "TMP": str(profile / "tmp"),
           "XDG_CACHE_HOME": str(work / "xdg")}
    base = [git / "bin", git / "cmd", Path(sys.executable).parent, pwsh, Path(rustup).parent, system / "System32",
            system, system / "System32/Wbem", system / "System32/WindowsPowerShell/v1.0"]
    for name in [name for name in env if name.upper() == "PATH"]:
        del env[name]
    env["PATH"] = os.pathsep.join(map(str, base))
    # The runner's image has LLVM, whose llvm-readobj a step calls. Rust's own tools have it.
    toolchain = re.search(r'channel *= *"([^"]+)"', (work / "src/clients/desktop/rust-toolchain.toml").read_text())
    with log_path.open("a") as log:
        subprocess.run([rustup, "toolchain", "install", toolchain[1], "--profile", "minimal", "--no-self-update", "--component",
                        "llvm-tools"], env=env, check=True, stdout=log, stderr=log)
    sysroot = rustup_home / "toolchains" / f"{toolchain[1]}-x86_64-pc-windows-msvc"
    env["PATH"] += os.pathsep + str(sysroot / "lib/rustlib/x86_64-pc-windows-msvc/bin")
    command = act_command(spec, act_binary("Windows"), work / "src", work, cache, sys.executable, Path(__file__))
    return act(spec, work / "src", log_path, command, env, deadline)


def lock():
    """One job at a time on a machine. On the Mac, check.py also takes mac-check.sh's lock."""
    file = open(ROOT / "lock", "a+")
    if WINDOWS:
        import msvcrt

        file.seek(0)
        while True:
            try:
                msvcrt.locking(file.fileno(), msvcrt.LK_NBLCK, 1)
                return file
            except OSError:
                time.sleep(5)
    import fcntl

    fcntl.flock(file, fcntl.LOCK_EX)
    return file


def run(spec):
    ROOT.mkdir(parents=True, exist_ok=True)
    held = lock()
    began = time.monotonic()
    logs = ROOT / "logs"
    log_path = logs / spec["run"] / f"{spec['id']}.log"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    for old in logs.iterdir():
        if old.stat().st_mtime < time.time() - 7 * 86400:
            remove(old)
    # Short, as Windows paths and Unix socket paths are.
    remove(ROOT / "w")
    work = ROOT / "w" / spec["id"]
    work.mkdir(parents=True)
    try:
        checkout(spec, work / "src", log_path)
        machine = {"Linux": linux, "Darwin": mac, "Windows": windows}[platform.system()]
        result = machine(spec, work, log_path, began + LIMIT_S)
        if result["status"] != "PASS":
            # What the workflow uploads when its proofs fail.
            for folder in work.glob("artifacts/proofs-*"):
                shutil.copytree(folder, log_path.parent / f"{spec['id']}-{folder.name}", dirs_exist_ok=True)
    except (Exception, SystemExit) as error:
        result = {"status": "NOT RUN", "reason": f"{type(error).__name__}: {error}"[:500]}
    finally:
        try:
            remove(work)
        except OSError as error:
            say(f"Left {work}: {error}")
    result.update(seconds=round(time.monotonic() - began), log=str(log_path))
    say("RESULT " + json.dumps(result))
    held.close()


def main():
    command, argument = sys.argv[1], sys.argv[2]
    if command == "action":
        globals()["action_" + argument.replace("-", "_")]()
    elif command == "inside":
        sys.exit(inside(json.loads(base64.b64decode(argument))))
    else:
        run(json.loads(base64.b64decode(argument)))
        if WINDOWS:
            shutil.rmtree(HERE, ignore_errors=True)


if __name__ == "__main__":
    main()
