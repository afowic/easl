#!/usr/bin/env bash
# Every check that needs no Mac, in an environment this script owns. portable.yml runs it on GitHub, and
# scripts/hearth-check.sh runs it on the Linux host. Usage: scripts/check-portable.sh
set -uo pipefail
cd "$(dirname "$0")/.."

if [[ $(uname -s) != Linux ]]; then
  echo "$0 runs on Linux: easld's tests fail on a Mac for its long temporary path, case-insensitive disk and Homebrew zmx." >&2
  echo "Push the commit, then run scripts/hearth-check.sh." >&2
  exit 2
fi

# Short, as Unix socket paths hold about 100 bytes and the tests' own directories take most of them. Without a
# dot, at which codex-trust.test.ts would split the path.
TMPDIR=$(mktemp -d /tmp/easl-XXXXXX)
export TMPDIR
trap 'chmod -R u+w "$TMPDIR"; rm -rf "$TMPDIR"' EXIT
export PATH="$TMPDIR/zmx:$PATH"

failed=()
step() {
  local name=$1 dir=$2 start=$SECONDS
  shift 2
  if (cd "$dir" && "$@") > "$TMPDIR/$name.log" 2>&1; then
    echo "PASS $name $((SECONDS - start))s"
  else
    echo "FAIL $name $((SECONDS - start))s"
    grep -E '^ *--- FAIL|^FAIL|panic:' "$TMPDIR/$name.log"
    tail -n 40 "$TMPDIR/$name.log"
    failed+=("$name")
  fi
}
formatted() { local files; files=$(gofmt -l .) && [[ -z $files ]] || { echo "Run gofmt -w on: $files"; return 1; }; }

go version
echo "bun $(bun --version)"
step fork-files . scripts/check-fork-files.sh
step codec-suites . scripts/check-codec-suites.sh
step main-io . scripts/check-main-io.py
step wallclock-bounds . scripts/check-wallclock-bounds.sh
step toolchain-pins . python3 scripts/check-toolchain-pins.py
step zmx . scripts/fetch-zmx.sh "$TMPDIR/zmx"
step generated . bun scripts/gen-clients.ts --check
step easld-vet easld go vet ./...
step easld-test easld go test -p 2 ./...
step easld-linux easld env GOOS=linux GOARCH=amd64 go build ./...
step easld-macos easld env GOOS=darwin GOARCH=arm64 go build ./...
step easld-format easld formatted
step conformance-vet conformance go vet ./...
step conformance-test conformance go test ./...
step conformance-format conformance formatted
step python-client clients/python python3 -m unittest
step ts-client . bun test clients/ts
step cli . bun test cli
step agent-hooks . bun test extensions/agent-hooks
step rotate-lead . bun test scripts/rotate-lead.test.ts
step scripts . python3 -m unittest discover -s scripts

if ((${#failed[@]})); then echo "FAILED: ${failed[*]}"; exit 1; fi
echo "All portable checks passed."
