#!/usr/bin/env bash
# The upstream files that every fork release used to edit must be as in the upstream commit that is merged,
# so that they never conflict. Usage: scripts/check-fork-files.sh [REVISION]
set -euo pipefail
cd "$(dirname "$0")/.."
revision=${1:-HEAD}
files=(VERSION CHANGELOG.md clients/python/pyproject.toml clients/ts/package.json extensions/claude/.claude-plugin/plugin.json)

git fetch -q --no-tags https://github.com/twaldin/easl.git main
base=$(git merge-base "$revision" FETCH_HEAD)
changed=$(git diff --name-only "$base" "$revision" -- "${files[@]}")
if [[ -n $changed ]]; then
  echo "These belong to upstream and differ from its ${base:0:8}:" $changed >&2
  echo "Put the fork's version in FORK_VERSION and its notes in CHANGELOG-FORK.md, then run: git checkout ${base:0:8} --" $changed >&2
  exit 1
fi
version=$(git show "$revision:FORK_VERSION")
if ! git show "$revision:CHANGELOG-FORK.md" | grep -qxF "## $version"; then
  echo "CHANGELOG-FORK.md has no section '## $version', the version in FORK_VERSION." >&2
  exit 1
fi
