#!/usr/bin/env bash
# Runs scripts/check-portable.sh for a pushed commit on the Linux host, as a Hearth job, and exits as it does, or 75
# if there is no result after 30 minutes.
# Usage: scripts/hearth-check.sh [REVISION]
set -euo pipefail
cd "$(dirname "$0")/.."
sha=$(git rev-parse --verify "${1:-HEAD}^{commit}")
go=$(awk '$1 == "go" { print $2 }' easld/go.mod)

scripts/on-check-host.sh "$sha" "$go" <<'REMOTE'
set -euo pipefail
export PATH=$HOME/.local/bin:$PATH
sha=$1 go=$2 log=$HOME/easl-ci/$1.log
mkdir -p ~/easl-ci
cat > ~/easl-ci/run.sh <<'JOB'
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
JOB
rm -f "$log" "$log.exit"
hearth submit-shell --project easl-ci --title "easl ${sha:0:8}" --pin "$(hostname)" \
  --cmd "bash $HOME/easl-ci/run.sh $sha $go > $log 2>&1; echo \$? > $log.exit"
for ((i = 0; i < 600; i++)); do
  if [[ -s $log.exit ]]; then cat "$log"; exit "$(cat "$log.exit")"; fi
  sleep 3
done
echo "No result after 30 minutes. See: hearth status" >&2
exit 75
REMOTE
