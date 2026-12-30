# Zoom

## Sub-features

- `zoom-pinch` zooms at the pointer with a pinch.
- `zoom-steps` animates Command-=, Command-minus, Command-0 and Command-9.
- `zoom-tiles` flies to the next or previous tile from the tile bar or the View menu.
- `zoom-limits` stops at the limits, which a setting widens.

## Driving it with dev.sh

Run `scripts/verify-mac.sh zoom`. `Tests/BoardZoom` and `Tests/BoardDiagonalScroll` check positions and limits. `Tests/ZoomCost` limits what a step costs.

## The cost limits

- They count CPU instructions, so other work on the Mac barely changes them. A new Mac, macOS or window size can.
- Going over is a regression until shown otherwise. Compare with the last release on the same Mac before you change a limit, and give both numbers in the pull request.
- A window nobody can see skips the step animation, so visible and hidden windows have their own limits. The pinch limit catches 0.5.2 in a visible window. The hidden limits come from earlier runs without the animation and have not been checked in a window known to be hidden. The visible tile-step limit only catches a large regression: 0.5.6 costs about 5800, more than the 4750 of 0.5.2.
- `NOT MEASURED` (exit 75) means that the window was covered or uncovered during the test. Run it again.
- Neither shows dropped frames. For those, follow [the performance procedure](../performance.md).
