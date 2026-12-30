#!/usr/bin/env bash
# A Go test that holds a duration to a fixed limit fails by chance on a busy runner (#381, #392), so a change may
# not add one. Upstream's own are those in the upstream commit that is merged, so merging it never fails this.
# Usage: scripts/check-wallclock-bounds.sh [REVISION [BASE]], by default the working tree against that commit.
set -euo pipefail
cd "$(dirname "$0")/.."
revision=${1:-} base=${2:-}
if [[ -z $base ]]; then
  git fetch -q --no-tags https://github.com/twaldin/easl.git main
  base=$(git merge-base "${revision:-HEAD}" FETCH_HEAD)
fi

# More than a constant duration, or router's stalled(), which is 50 ms.
bound='>=? *([0-9_.]+ *\* *)?time\.(Nanosecond|Microsecond|Millisecond|Second|Minute|Hour)([^A-Za-z]|$)|(^|[^A-Za-z_])stalled\('
# The lines on stdin that hold a limit and no exception that is still in date.
limits() {
  { grep -E "$bound" || true; } | awk -v today="$(date +%F)" '
    match($0, /\/\/ wall-clock ok until [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9], approved by [^:]+: ./) &&
      substr($0, RSTART + 23, 10) >= today { next }
    { print }'
}

tests=('easld/*_test.go' 'conformance/*_test.go')
status=0
while IFS= read -r file; do
  new=$(if [[ -n $revision ]]; then git show "$revision:$file"; else cat "$file"; fi | limits)
  old=$({ git show "$base:$file" 2>/dev/null || true; } | limits)  # A file the change adds has none.
  more=$(($(grep -c . <<< "$new" || true) - $(grep -c . <<< "$old" || true)))
  if ((more > 0)); then
    echo "$file: $more more fixed time limit(s) than in ${base:0:8}. A busy runner passes them by chance. Added:" >&2
    added=$(git diff -U0 "$base" ${revision:+"$revision"} -- "$file" | sed -n 's/^+//p' | limits)
    printf '%s\n' "${added:-$new}" >&2  # git diff says nothing of an untracked file.
    status=1
  fi
done < <(
  git diff --name-only --no-renames --diff-filter=d "$base" ${revision:+"$revision"} -- "${tests[@]}"
  if [[ -z $revision ]]; then git ls-files --others --exclude-standard -- "${tests[@]}"; fi
)
if ((status)); then
  cat >&2 <<'HELP'
Instead, do one of these:
  compare with the time the request itself took: heldBriefly, easld/internal/router/inbox_notice_test.go
  count the work instead of timing it: tried, easld/internal/mention/frame_tree_test.go
  wait for the event itself, with a timeout far longer than it can take
If only a fixed limit can show the bug, ask a person, then end the line with
  // wall-clock ok until YYYY-MM-DD, approved by NAME: reason
HELP
fi
exit $status
