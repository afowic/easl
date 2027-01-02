#!/usr/bin/env bash
# Gets, for a pushed commit of afowic/easl, a result for each job that a change to Easl Desktop has: the commit's own
# desktop.yml on Linux, macOS and Windows, its desktop-proofs.yml, and the fork's portable checks if it has them.
# GitHub runs the workflows. A job that it has no result for runs here: Linux on ubuntuserver, macOS on the M5 (also
# after ten minutes in GitHub's queue) and Windows on quan-pc. What failed runs once more, and passes if it passes then.
# Results are kept for a commit, so that the next check of it runs only what has not passed. Posts the commit status
# `desktop-local`, which scripts/upstream-pr.sh asks for. Exits 0 only if every job ran and passed, 1 if one failed, 75
# if one did not run.
# Usage: scripts/desktop-check.sh [--only JOB]... COMMIT
exec python3 "$(dirname "$0")/desktop_check/check.py" "$@"
