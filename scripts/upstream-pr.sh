#!/usr/bin/env bash
# Opens a pull request to twaldin/easl from the current branch, if a change to Easl Desktop passed
# scripts/desktop-check.sh. Usage: scripts/upstream-pr.sh [GH_PR_CREATE_ARGS...]
set -euo pipefail
cd "$(dirname "$0")/.."
sha=$(git rev-parse HEAD)
branch=$(git branch --show-current)
git fetch -q --no-tags https://github.com/twaldin/easl.git main
changed=$(git diff --name-only FETCH_HEAD...HEAD -- clients/desktop scripts/fetch-zmx.sh '.github/workflows/desktop*')
if [[ -n $changed ]]; then
  state=$(gh api "repos/afowic/easl/commits/$sha/statuses" --jq 'map(select(.context == "desktop-local"))[0].state')
  if [[ $state != success ]]; then
    echo "desktop-local is '${state:-missing}' on $sha. Push it, then run: scripts/desktop-check.sh" >&2
    exit 1
  fi
fi
# The last --head wins: the pull request is for the branch that has the checked commit, and nothing else.
if [[ $(git ls-remote https://github.com/afowic/easl.git "refs/heads/$branch" | cut -f1) != "$sha" ]]; then
  echo "afowic/easl's $branch is not at $sha. Push it first." >&2
  exit 1
fi
exec gh pr create -R twaldin/easl "$@" --head "afowic:$branch"
