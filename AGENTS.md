# easl fork

afowic/easl, a fork of twaldin/easl. `origin` is upstream; push only to `fork`. How to test: `docs/testing.md`.

| Rule | What enforces it |
| --- | --- |
| The fork's version is in `FORK_VERSION` and its notes are in `CHANGELOG-FORK.md`. `VERSION`, `CHANGELOG.md` and the client manifests stay as upstream has them | `scripts/check-fork-files.sh`, in `portable` |
| Run the checks that need no Mac with `scripts/hearth-check.sh`, never `go test` on the Mac | `scripts/check-portable.sh` refuses to run on macOS. A Go test binary exits there (`conformance/nomac`), and `scripts/test_fork_checks.py`, in `portable`, fails on a package without it |
| A core test suite that uses VideoToolbox has `@Suite(.hardwareCodec)`, so that it is skipped on this Mac | `scripts/check-codec-suites.sh`, in `portable` |
| A run that failed only because GitHub had no Mac runner is rerun | `.github/workflows/rerun-unacquired.yml` |
| A change to the Mac app passes on a Mac before it merges: GitHub's Mac jobs, or `scripts/mac-check.sh` on the M5 | The required status `mac`, from `.github/workflows/mac-gate.yml` and `scripts/mac-check.sh` |
| Zooming and stepping between tiles stay under a cost limit | `Tests/ZoomCost`, in `scripts/verify-mac.sh` |
| `scripts/mac-check.sh` runs fewer tests than GitHub's Mac jobs. Before a merge, name the jobs that never ran: a job cancelled without a runner tested nothing | Nothing: a judgment call |
| Files are checked out with LF, also on Windows | `.gitattributes`, and `scripts/test_fork_checks.py` in `portable` |
| A check script reaches ubuntuserver only through `scripts/on-check-host.sh`, which also works on ubuntuserver itself | `scripts/test_fork_checks.py`, in `portable`, for the three scripts that do |
| A check that ran nothing is not a pass: it exits 75 | `scripts/test_fork_checks.py`, in `portable`, for `verify-mac.sh` and `nightly.sh`. A new check script needs its own case there |
| `main` is checked every night, and a failure that repeats gets a pull request | `scripts/nightly.sh` on ubuntuserver |
| The Mac app adds no file I/O on the main actor: use `offPool`, `ClientFiles.read`/`enqueue` or `BoardStore` | `scripts/check-main-io.py`, in `portable`. It does not follow calls into helpers |
| A Go test does not add a fixed limit on a measured duration | `scripts/check-wallclock-bounds.sh`, in `portable` |
| A change to Easl Desktop passes its X11 proofs before it merges | `.github/workflows/desktop-proofs.yml` runs them on the pull request. Its jobs are not required, as a pull request that its path filter skips would wait for them forever, so read them. `scripts/desktop-check.sh` runs them before a push to a pull request |
| A pull request to twaldin/easl opens only after all its CI passed on that commit: push, run `scripts/desktop-check.sh COMMIT`, then open it with `scripts/upstream-pr.sh` | `scripts/upstream-pr.sh`, which asks for the status `desktop-local` for a change to Easl Desktop. Proofs that fail at the merge base too, with the same message, are not run again for three days, and pass only with `--base-failures BODY_FILE`, and the body has to name them. Not enforced: `gh pr create` or the website, pushes to a pull request that is already open, and `ci.yml`'s jobs for a change outside Easl Desktop |
| A desktop job that did not run, or a skipped proof, is not a pass | `scripts/test_fork_checks.py`, in `portable`, for `scripts/desktop-check.sh` |
| The X11 proofs take the window's and the prompt bar's sizes from the viewer's source, not from a copy | `sizes` in `clients/desktop/tests/prove_x11.py`, which stops when a size has no such name. A new fixed position in a proof is not caught |
| A test sees no program or state of the machine it runs on, such as Homebrew's tools or the user's zmx sessions | Nothing in general. The stand-ins in `Fixture` (`clients/desktop/src/terminal_pty.rs`) and `scripts/test_fork_checks.py` cover the two that happened |
| Toolchain versions are pinned and each repeat agrees: Swift comes from `scripts/select-ci-swift.sh`, and Go, Rust, Bun and zmx match everywhere they are named | `scripts/check-toolchain-pins.py`, in `portable` |
| A reply or deferred input applies only if the board opening, object revision and session it was asked under still hold | Nothing: a judgment call |
