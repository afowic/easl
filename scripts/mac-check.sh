#!/usr/bin/env bash
# Runs scripts/verify-mac.sh for a pushed commit on the M5, as a Hearth job, and reports the result to GitHub as the
# commit status `mac`, which main requires. Exits 0 on a pass, 1 on a failure, 75 if the M5 did not run or could not measure it.
# Usage: scripts/mac-check.sh [REVISION]   (EASL_CHECK_HOST: the ssh host, ubuntuserver by default)
set -euo pipefail
cd "$(dirname "$0")/.."
sha=$(git rev-parse --verify "${1:-HEAD}^{commit}")

ssh "${EASL_CHECK_HOST:-ubuntuserver}" "bash -s $sha" <<'REMOTE'
set -euo pipefail
sha=$1
export PATH=$HOME/.local/bin:$PATH
report() { gh api -X POST "repos/afowic/easl/statuses/$sha" -f context=mac -f state="$1" -f description="$2" > /dev/null; }
api() { curl -fsS --max-time 15 http://127.0.0.1:8787/api/jobs; }

on_mac="set -e; mkdir -p ~/easl-ci; cd ~/easl-ci; [ -d check ] || git clone -q https://github.com/afowic/easl.git check;"
on_mac+=" cd check; git fetch -q origin; git checkout -qf $sha; scripts/verify-mac.sh"
title="easl mac ${sha:0:8} $(date +%s)"
report pending "Running on the M5"
hearth submit-shell --project easl-ci --title "$title" --backend Metal --pin macbook-pro-m5 \
  --cmd "/usr/bin/lockf -k /tmp/easl-mac-check.lock /usr/bin/caffeinate -i /bin/bash -c $(printf %q "$on_mac")" > /dev/null

job='{}'
for ((i = 0; i < 720; i++)); do
  sleep 10
  job=$(api | jq -c --arg t "$title" 'first(.jobs[] | select(.title == $t))') || continue
  if jq -e '.status | IN("verified", "failed", "cancelled")' <<< "$job" > /dev/null; then break; fi
done
log=$(jq -r '.artifact_path // empty' <<< "$job")
if [[ -s $log ]]; then cat "$log"; else jq -r '.log_tail, .error_message' <<< "$job"; fi
code=$(jq -r '.exit_code // empty' <<< "$job")
if [[ $(jq -r .status <<< "$job") == cancelled || -z $code ]]; then
  report error "The M5 did not run it: Hearth job $(jq -r '.status // "missing"' <<< "$job")"
  exit 75
fi
if [[ $code == 75 ]]; then report error "Not measured on the M5: run it again"; exit 75; fi
if [[ $code == 0 ]]; then report success "Passed on the M5"; exit 0; fi
report failure "Failed on the M5"
exit 1
REMOTE
