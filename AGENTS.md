# easl fork

afowic/easl, a fork of twaldin/easl. `origin` is upstream; push only to `fork`. How to test: `docs/testing.md`.

| Rule | What enforces it |
| --- | --- |
| The fork's version is in `FORK_VERSION` and its notes are in `CHANGELOG-FORK.md`. `VERSION`, `CHANGELOG.md` and the client manifests stay as upstream has them | `scripts/check-fork-files.sh`, in `portable` |
| Run the checks that need no Mac with `scripts/hearth-check.sh`, never `go test` on the Mac | `scripts/check-portable.sh` refuses to run on macOS. Nothing stops a bare `go test` |
| A core test suite that uses VideoToolbox has `@Suite(.hardwareCodec)`, so that it is skipped on this Mac | `scripts/check-codec-suites.sh`, in `portable` |
| A run that failed only because GitHub had no Mac runner is rerun | `.github/workflows/rerun-unacquired.yml` |
| A change to the Mac app passes on a Mac before it merges: GitHub's Mac jobs, or `scripts/mac-check.sh` on the M5 | The required status `mac`, from `.github/workflows/mac-gate.yml` and `scripts/mac-check.sh` |
| Zooming and stepping between tiles stay under a cost limit | `Tests/ZoomCost`, in `scripts/verify-mac.sh` |
| `scripts/mac-check.sh` runs fewer tests than GitHub's Mac jobs. Before a merge, name the jobs that never ran: a job cancelled without a runner tested nothing | Nothing: a judgment call |
| Files are checked out with LF, also on Windows | `.gitattributes`, and `scripts/test_fork_checks.py` in `portable` |
| A check script reaches ubuntuserver only through `scripts/on-check-host.sh`, which also works on ubuntuserver itself | `scripts/test_fork_checks.py`, in `portable`, for the three scripts that do |
| A check that ran nothing is not a pass: it exits 75 | `scripts/test_fork_checks.py`, in `portable`, for `verify-mac.sh` and `nightly.sh`. A new check script needs its own case there |
| `main` is checked every night, and a failure that repeats gets a pull request | `scripts/nightly.sh` on ubuntuserver |
