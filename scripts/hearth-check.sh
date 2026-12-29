#!/usr/bin/env bash
# Runs scripts/check-portable.sh for a pushed commit on the Linux host, as a Hearth job, and exits as it does.
# Usage: scripts/hearth-check.sh [REVISION]   (EASL_CHECK_HOST: the ssh host, ubuntuserver by default)
set -euo pipefail
cd "$(dirname "$0")/.."
host=${EASL_CHECK_HOST:-ubuntuserver}
sha=$(git rev-parse --verify "${1:-HEAD}^{commit}")
go=$(awk '$1 == "go" { print $2 }' easld/go.mod)

ssh "$host" 'mkdir -p ~/easl-ci && cat > ~/easl-ci/run.sh' <<'REMOTE'
set -euo pipefail
sha=$1 go=$2 root=$HOME/easl-ci
export PATH=$HOME/.local/bin:/usr/bin:/bin GOTOOLCHAIN=local
if [[ ! -x $root/go$go/bin/go ]]; then
  file=go$go.linux-amd64.tar.gz
  want=$(curl -fsSL 'https://go.dev/dl/?mode=json&include=all' | python3 -c 'import json, sys
print(next(f["sha256"] for r in json.load(sys.stdin) for f in r["files"] if f["filename"] == sys.argv[1]))' "$file")
  curl -fsSL -o "$root/$file" "https://go.dev/dl/$file"
  echo "$want  $root/$file" | sha256sum -c --quiet -
  mkdir -p "$root/go$go.part"
  tar -xzf "$root/$file" -C "$root/go$go.part" --strip-components=1
  mv "$root/go$go.part" "$root/go$go"
  rm "$root/$file"
fi
export PATH=$root/go$go/bin:$PATH
work=$(mktemp -d "$root/src.XXXXXX")
trap 'rm -rf "$work"' EXIT
git clone -q --filter=blob:none https://github.com/afowic/easl.git "$work"
git -C "$work" checkout -q "$sha" || { echo "Push $sha first."; exit 1; }
"$work/scripts/check-portable.sh"
REMOTE

log="easl-ci/$sha.log"
ssh "$host" "rm -f $log $log.exit; hearth submit-shell --project easl-ci --title 'easl ${sha:0:8}' --pin $host \
  --cmd 'bash \$HOME/easl-ci/run.sh $sha $go > \$HOME/$log 2>&1; echo \$? > \$HOME/$log.exit'"
ssh "$host" "timeout 1800 sh -c 'until [ -s $log.exit ]; do sleep 3; done'; cat $log; exit \$(cat $log.exit)"
