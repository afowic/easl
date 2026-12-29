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
- The tile step catches a regression like the one in 0.5.2. The pinch cost was the same in 0.5.2 and 0.5.6, so its limit only catches a much larger one.
- Neither shows dropped frames. For those, follow [the performance procedure](../performance.md).
