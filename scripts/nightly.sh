#!/usr/bin/env bash
# Checks main every night on the Hearth host. A failure that happens twice goes to an agent, which opens a pull
# request. Nothing here merges.
#   scripts/nightly.sh             check main once; a commit that already passed is not checked again
#   scripts/nightly.sh --no-agent  the same, but only report a failure
#   scripts/nightly.sh install     add the systemd user timer
set -euo pipefail
root=$HOME/easl-ci/nightly
repo=$root/repo
url=https://github.com/afowic/easl.git
export PATH=$HOME/.local/bin:$PATH

if [[ ${1:-} == install ]]; then
  units=$HOME/.config/systemd/user
  mkdir -p "$units" "$root"
  cat > "$units/easl-nightly.service" <<UNIT
[Unit]
Description=Check main of the easl fork

[Service]
Type=oneshot
TimeoutStartSec=8h
ExecStart=/bin/bash -c '[ -d $repo ] || git clone -q $url $repo; cd $repo && git fetch -q origin main && git checkout -qf origin/main && exec scripts/nightly.sh'
UNIT
  cat > "$units/easl-nightly.timer" <<'UNIT'
[Unit]
Description=Check main of the easl fork every night

[Timer]
OnCalendar=*-*-* 05:00:00 America/Chicago

[Install]
WantedBy=timers.target
UNIT
  systemctl --user daemon-reload
  systemctl --user enable --now easl-nightly.timer
  systemctl --user list-timers easl-nightly.timer --no-pager
  exit
fi

cd "$(dirname "$0")/.."
mkdir -p "$root"
exec 9> "$root/lock"
flock -n 9 || { echo "Already running."; exit; }
git fetch -q origin main
sha=$(git rev-parse origin/main)
if [[ -e $root/$sha.passed ]]; then echo "$sha already passed."; exit; fi

# The two check scripts reach this host with ssh. Here they are on it already. Like ssh, start in the home folder.
ssh() { shift; (cd && bash -c "$*"); }
export -f ssh
broken=()
for check in hearth-check mac-check; do
  for try in 1 2; do
    log=$root/$sha.$check.$try.log
    code=0
    "scripts/$check.sh" "$sha" > "$log" 2>&1 < /dev/null || code=$?
    echo "$check, try $try: exit $code ($log)"
    if ((code == 0)); then break; fi
    if ((code == 75)); then echo "$check did not run, so $sha stays unchecked."; exit 75; fi
    if ((try == 2)); then broken+=("$check"); fi
  done
done
if ((${#broken[@]} == 0)); then touch "$root/$sha.passed"; echo "$sha passed."; exit; fi
echo "$sha fails twice in a row: ${broken[*]}"
if [[ ${1:-} == --no-agent ]]; then exit 1; fi

open=$(gh pr list -R afowic/easl --json url,headRefName --jq '[.[] | select(.headRefName | startswith("nightly/")) | .url] | join(" ")')
if [[ -n $open ]]; then echo "A nightly pull request is still open: $open"; exit 1; fi
branch=nightly/fix-${sha:0:8}
work=$(mktemp -d "$root/fix.XXXXXX")
trap 'rm -rf "$work"' EXIT
git clone -q "$url" "$work"
cd "$work"
git switch -q -c "$branch" "$sha"
git config user.name "$(gh api user --jq .login)"
git config user.email "$(gh api user --jq '"\(.id)+\(.login)@users.noreply.github.com"')"
timeout 2h omp -p --no-session --wait-async --max-cost=10 "The nightly check of afowic/easl fails on main at $sha, twice in a row.
Failing scripts: ${broken[*]}. Logs: $(printf "$root/$sha.%s.2.log " "${broken[@]}")
You are in a private clone, on branch $branch. Read AGENTS.md first.
1. Find the cause and fix it there. Never raise a limit, or skip or loosen a check, to make it pass. If the check itself is wrong, say why in the pull request.
2. Commit and push the branch, then run each failing script on it. From this host, define this first: ssh() { shift; (cd && bash -c \"\$*\"); }; export -f ssh
   They take minutes and must exit 0. Exit 75 means that the Mac did not run it.
3. Open one pull request to main of afowic/easl with the failure, the cause, the fix and the results. If you could not fix it, open it as a draft with what you found.
Do not merge, do not push to main, and do not open issues." < /dev/null 9>&-
