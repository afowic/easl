#!/usr/bin/env bash
# Runs the bash script on stdin on the Linux check host, in the home folder, and exits as it does. This is the only
# way to that host: it is the same from another machine, over ssh, and on the host itself.
# Usage: scripts/on-check-host.sh ARG... < SCRIPT   (EASL_CHECK_HOST: user@host)
set -euo pipefail
host=${EASL_CHECK_HOST:-quan@ubuntuserver}
if [[ $(hostname) == "${host#*@}" ]]; then
  cd
  exec bash -c "$(cat)" on-check-host "$@"
fi
# The script is read whole before it starts, so that no command in it can take the rest as its input.
exec ssh -o BatchMode=yes "$host" "bash -c \"\$(cat)\" on-check-host $(printf '%q ' "$@")"
