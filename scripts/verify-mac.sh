#!/usr/bin/env bash
# Builds this checkout and checks it on a Mac: native tests, then a private copy of the app with its own home and a
# scratch board, so that the installed app and its boards are not touched. No test here uses the video codecs.
# Exits 0 on a pass, 1 on a failure, 75 if nothing failed but a test could not measure.
# Usage: scripts/verify-mac.sh [panel] [move] [zoom]   (all three by default)
set -uo pipefail
cd "$(dirname "$0")/.." || exit
if [[ $(uname -s) != Darwin ]]; then echo "$0 runs on a Mac. From elsewhere: scripts/mac-check.sh" >&2; exit 2; fi
export PATH="/opt/homebrew/bin:$HOME/.bun/bin:$PATH"
areas=" ${*:-panel move zoom} "
for area in $areas; do
  case $area in panel | move | zoom) ;; *) echo "No area '$area': panel, move or zoom." >&2; exit 2 ;; esac
done
wants() { [[ $areas == *" $1 "* ]]; }

work=$(mktemp -d /tmp/easl-mac.XXXXXX)
export EASL_DEV_HOME="$work/home" EASL_DEV_APP="$PWD/.build/verify.app"
export EASL_DEV_FRAME="60 60 1200 760" EASL_DEV_EXTERNAL_OPEN=log
trap 'scripts/dev.sh stop > /dev/null 2>&1; rm -rf "$work"' EXIT
trap 'exit 130' INT TERM

failed=()
unmeasured=()
step() {
  local name=$1 start=$SECONDS code
  shift
  if "$@" > "$work/$name.log" 2>&1; then
    echo "PASS $name $((SECONDS - start))s"
    sed -nE 's/^(PASS|FAIL) /  &/p' "$work/$name.log" | cut -c1-200
    return 0
  else
    code=$?
    if ((code == 75)); then
      echo "NOT MEASURED $name"
      unmeasured+=("$name")
      return 0
    fi
    echo "FAIL $name $((SECONDS - start))s"
    tail -n 40 "$work/$name.log" | cut -c1-300
    failed+=("$name")
    return 1
  fi
}
# For a step that the later ones need: they did not run, so this is never a pass.
stop() { echo "FAILED: ${failed[*]}. The steps after it did not run."; exit 1; }

# Runs a test in an instance of its own: a test leaves its zoom, position and settings behind.
live() {
  export EASL_DEV_HOME="$work/$1"
  mkdir -p "$EASL_DEV_HOME" "$work/$1-board"
  echo '{"dismissed":true}' > "$EASL_DEV_HOME/get-started.json"
  step "$1-launch" scripts/dev.sh start "$work/$1-board" || stop
  step "$1" python3 "${@:2}"
  scripts/dev.sh stop > /dev/null 2>&1
}

echo "easl $(git rev-parse --short HEAD), macOS $(sw_vers -productVersion)"
if wants panel || wants move; then
  step build-debug nice swift build --build-system native -j 6 --product Easl || stop
  bin=$(swift build --build-system native --show-bin-path 2> /dev/null)
  if wants panel; then step work-panel python3 Tests/WorkPanel/run.py --bin-path "$bin"; fi
  if wants move; then step move-escape python3 Tests/MoveEscape/run.py --bin-path "$bin"; fi
fi
if wants move || wants zoom; then
  step build-release nice swift build -j 8 -c release --product Easl || stop
  step bundle env EASL_BUNDLE_APP="$EASL_DEV_APP" scripts/bundle.sh release || stop
  if wants zoom; then
    live tile-step-cost Tests/ZoomCost/run.py tile-step
    live pinch-cost Tests/ZoomCost/run.py pinch
    live board-zoom Tests/BoardZoom/run.py
    live diagonal-scroll Tests/BoardDiagonalScroll/run.py
  fi
  if wants move; then live tile-move Tests/TileMove/run.py; fi
fi
if ((${#failed[@]})); then echo "FAILED: ${failed[*]}"; exit 1; fi
if ((${#unmeasured[@]})); then echo "NOT MEASURED: ${unmeasured[*]}. Run it again."; exit 75; fi
echo "All Mac checks passed:$areas"
