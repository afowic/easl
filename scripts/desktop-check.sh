#!/usr/bin/env bash
# Runs, for a pushed commit of afowic/easl, what GitHub runs for a change to Easl Desktop: that commit's
# desktop.yml on Linux (ubuntuserver), macOS (the M5) and Windows (quan-pc), its desktop-proofs.yml, and the
# fork's portable checks if the commit has them. Posts the commit status `desktop-local`, which
# scripts/upstream-pr.sh asks for. Exits 0 only if every job ran and passed, 1 if one failed, 75 if one did not run.
# Usage: scripts/desktop-check.sh [--only JOB]... [REVISION]
exec python3 "$(dirname "$0")/desktop_check/check.py" "$@"
