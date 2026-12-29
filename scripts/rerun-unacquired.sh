#!/usr/bin/env bash
# Reruns a failed workflow run when no job of it failed on a runner: GitHub only had none to give.
# Usage: scripts/rerun-unacquired.sh RUN_ID [--dry-run]   (GH_REPO: owner/name)
set -euo pipefail
run=$1
limit=10
read -r conclusion attempt < <(gh api "repos/$GH_REPO/actions/runs/$run" --jq '"\(.conclusion) \(.run_attempt)"')
if [[ $conclusion != failure ]]; then echo "Run $run: $conclusion, nothing to rerun."; exit; fi
jobs=$(gh api --paginate "repos/$GH_REPO/actions/runs/$run/jobs" \
  --jq '.jobs[] | select(.conclusion | IN("failure", "cancelled", "timed_out")) | "\(.runner_id // 0) \(.name)"')
real=$(awk '$1 != 0 { $1 = ""; print }' <<< "$jobs")
if [[ -n $real ]]; then echo "Run $run failed on a runner:$real"; exit; fi
if ((attempt >= limit)); then echo "Run $run: no runner in $attempt attempts, giving up."; exit; fi
echo "Run $run, attempt $attempt: no runner for$(awk '{ $1 = ""; printf "%s;", $0 }' <<< "$jobs")"
[[ ${2:-} == --dry-run ]] || gh run rerun "$run" --failed -R "$GH_REPO"
