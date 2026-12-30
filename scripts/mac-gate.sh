#!/usr/bin/env bash
# Sets the commit status `mac`, which main requires, from GitHub's side. The M5's side is scripts/mac-check.sh.
#   scripts/mac-gate.sh pull SHA   in a pull request's merge checkout: success if no Mac code changed, else pending
#   scripts/mac-gate.sh run ID     after a CI run: its result, if GitHub ran the Mac jobs
# (GH_REPO: owner/name)
set -euo pipefail
report() { gh api -X POST "repos/$GH_REPO/statuses/$1" -f context=mac -f state="$2" -f description="$3" > /dev/null; echo "$1 $2: $3"; }

case $1 in
  pull)
    sha=$2
    # Wider than the filter in ci.yml, which upstream owns: these files are not in the app either.
    other='^(easld/|conformance/|clients/desktop/|docs/|\.agents/|\.github/|[^/]*\.md$|FORK_VERSION$)'
    files=$(git diff --name-only --no-renames HEAD^1 HEAD)
    if ! grep -qvE "$other" <<< "$files"; then
      report "$sha" success "No Mac code changed"
    elif [[ $(gh api "repos/$GH_REPO/commits/$sha/status" --jq '[.statuses[] | select(.context == "mac")] | length') == 0 ]]; then
      report "$sha" pending "Run scripts/mac-check.sh, or wait for GitHub's Mac jobs"
    fi
    ;;
  run)
    sha=$(gh api "repos/$GH_REPO/actions/runs/$2" --jq .head_sha)
    # A job that never got a runner has no runner_id: it tested nothing, so it says nothing here.
    jobs=$(gh api --paginate "repos/$GH_REPO/actions/runs/$2/jobs" \
      --jq '.jobs[] | select(.name | IN("test", "native", "native-release")) | "\(.conclusion) \(.runner_id // 0) \(.name)"')
    broken=$(awk '$1 == "failure" && $2 != 0 { print $3 }' <<< "$jobs" | xargs)
    if [[ -n $broken ]]; then report "$sha" failure "Failed on GitHub: $broken"
    elif [[ $(grep -c '^success ' <<< "$jobs" || true) == 3 ]]; then report "$sha" success "GitHub's Mac jobs passed"
    else echo "$sha: GitHub did not finish the Mac jobs."; fi
    ;;
  *) echo "Usage: $0 pull SHA | run ID" >&2; exit 2 ;;
esac
