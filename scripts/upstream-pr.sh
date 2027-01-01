#!/usr/bin/env bash
# Opens a pull request to twaldin/easl from the branch of the checkout that it is run in, if a change to Easl Desktop
# passed scripts/desktop-check.sh. Run it by its path: a branch from twaldin/easl does not have it.
# Usage: scripts/upstream-pr.sh [--base-failures BODY_FILE] [GH_PR_CREATE_ARGS...]
#   --base-failures  also accept a check in which only proofs failed that fail at the merge base too, with the same
#                    message. BODY_FILE becomes the body, and has to name each of them.
set -euo pipefail
body=
if [[ ${1:-} == --base-failures ]]; then
  body=$2
  shift 2
  set -- "$@" --body-file "$body"
fi
sha=$(git rev-parse HEAD)
branch=$(git branch --show-current)
git fetch -q --no-tags https://github.com/twaldin/easl.git main
changed=$(git diff --name-only FETCH_HEAD...HEAD -- ':/clients/desktop' ':/scripts/fetch-zmx.sh' ':/.github/workflows/desktop*')
if [[ -n $changed ]]; then
  found=$(gh api "repos/afowic/easl/commits/$sha/statuses" \
    --jq 'map(select(.context == "desktop-local"))[0] | "\(.state) \(.description)"')
  if [[ -n $body && $found == "failure Only base failures: "* ]]; then
    for name in ${found#*: }; do
      grep -qF -- "\`$name\`" "$body" || { echo "$body does not name the failed proof \`$name\`." >&2; exit 1; }
    done
  elif [[ $found != "success "* ]]; then
    echo "desktop-local is '$found' on $sha. Push it, then run: scripts/desktop-check.sh" >&2
    exit 1
  fi
fi
# The last --head wins: the pull request is for the branch that has the checked commit, and nothing else.
if [[ $(git ls-remote https://github.com/afowic/easl.git "refs/heads/$branch" | cut -f1) != "$sha" ]]; then
  echo "afowic/easl's $branch is not at $sha. Push it first." >&2
  exit 1
fi
exec gh pr create -R twaldin/easl "$@" --head "afowic:$branch"
