# Changelog of the fork

The builds of afowic/easl. Upstream's notes are in CHANGELOG.md.

## Unreleased

- Easl Desktop has the Mac app's prompt bar: a **To** line with the terminals a prompt goes to, a list of terminals with their screens, mentions as numbered chips in the text, how many there are, and a **Send** button.
- Closing **Go to** (⌘P) with Esc puts you back in the note you were typing in, with the same text selected. Since 0.5.2, the keyboard went to the board.

## 0.5.6

- Merged upstream easl through Easl Desktop 0.3.6 and easl 0.3.16 for Mac. Their notes are in CHANGELOG.md.

## 0.5.5

- Replaced ad hoc `WorkPanel` view state with a pure deterministic `WorkPanelState` machine covering panel lifecycle, feed generation fencing, row/section folding, keyboard navigation (`↓`/`j`, `↑`/`k`, `←`, `→`, `Return`, `a`, `1`–`9`, `Tab`/`⇧Tab`, layered `Esc`, `h`), inline Ask/quick-reply flows, one-shot action guards, live board/feed deduplication by object ID, and non-redundant agent status formatting.
- Fixed `WorkPanel` layout and rendering bugs: centered `H` keycap pill badge with clean spacing beside `Work`, opaque `windowBackgroundColor` surface (no canvas dot bleed), full-width centered section cards and rows with consistent 8pt spacing (eliminating shrunk right-aligned cards and vertical voids), and explicit `work.json` hint on empty Pull Requests.
- Smooth display-link zoom animations for `⌘=`, `⌘-`, `⌘0`, `⌘9`, `TileBar` zoom presets, and discrete `⌘+scroll` notches (cubic ease-out in `1/zoom` space, chaining smoothly on rapid steps and respecting Reduce Motion), matching the feel of `TileBar` tile switching.
- Hardened `WorkFeedRunner` with generation tagging, `homeOverride` / configurable timeout and poll intervals, reset on reopen, and clean process-group termination on timeout or close.
- Added `WorkPanelStateTests` (including 500-step deterministic invariant fuzz), live `WorkFeedRunnerLiveTests`, and native AppKit `Tests/WorkPanel` geometry, opacity, keyboard navigation, and screenshot regression tests.

## 0.5.4

- Added the docked, resizable **Work & Running Jobs panel (`H`)** matching Easl Desktop's `~/.config/easl/work.json` v1 protocol (local and SSH host runner, 10s min poll, 20s timeout, process-group cleanup on close, `gh` Pull Requests fallback), with Needs You across all open boards, inline Ask answering & blocked-agent quick-reply, progress bars, foldable steps, nested groups, one-shot actions, safe image/video thumbnails, and a live `Work` badge in `TileBar`.
- Added `>` quick commands and open local/remote board switching inside `⌘P` (`NavigatorPanel`).
- Restored `B1` classic stacked `TileBar` + `ComposerBar` frosted pills (keeping unified status colors, overlay zoom pill + 4-corner handles, grouped `TileBar` up to 400%, and persistent group breadcrumb) and removed the 2D minimap, move-mode viewport ring, and viewport-pinned code popover.
- Updated stale `→` composer wording and added `TileBar` and Work panel (`H`) entries to `easl Basics`.

## 0.5.3

- Restored `NoteMath` direct vector drawing over cached typesets, fixing the 22% offscreen bitmap-cache overhead in `0.5.2`.
- Removed redundant nested `NSVisualEffectView` backdrops from `ComposerBar`, `TileBar`, and `CanvasMinimap`, added $O(1)$ tile-bar selection updates and $O(G+T)$ tile grouping, and skipped redundant minimap redraws/viewport transactions during pinch-zoom and tile stepping.

## 0.5.2

- Optimized pinch/pan/zoom rendering, board loading, and core I/O across canvas tiles, scene overlays, board storage, file indexing, socket transport, git diffs, and note math/source parsing.
- Added unified status colors across window chrome, target lists, asks/questions, and navigator views.
- Added overlay zoom pill with 4-corner tile resize handles and grouped `TileBar` dividers with zoom up to 400%.
- Added unified frosted bottom deck with mention count badge and `Send ⌘↩` button, collapsible 2D spatial minimap, persistent top-left group breadcrumb (surviving Hide Board Chrome), viewport-pinned 1× code popover, and move-mode viewport ring with clickable exit pill.

## 0.5.1

- Stepping through the tile bar, zooming and panning drop fewer frames on boards with many tiles. Moves follow the display's refresh rate, and tiles zoom as pictures instead of redrawing at each step.
- Notes with math come into view faster: formulas already typeset are reused. Still images decode in the background instead of in the middle of a pan.

## 0.5.0

- `easld` rejects unknown props from agents and scripts without changing the board. Use `props.markdown` for notes, `props.path` for images and videos, and `props.html` for HTML tiles. Create and upsert require that content; update can leave existing content alone. If one batch op fails, none are applied. Viewer edits and saved boards still accept legacy props.
- Easl Desktop labels tiles that are missing content and images it cannot read, instead of leaving them blank.
- Easl Desktop draws HTML and video tiles as soon as a board opens. On a board without image or code tiles they stayed blank until something else changed in the window.
- Easl Desktop shows the last picture of each page, video and browser tile at once when a board opens, in place of empty tiles until Chrome has drawn them all. The pictures stay on your machine, readable by you alone; `noPictures` in `settings.json` names the folders of boards that keep none.
- An HTML tile in Easl Desktop is drawn once its fonts and images are there. On a busy machine text could be missing for good. A page that takes too long is tried again a few times before its tile says so.
- A video tile in Easl Desktop always shows its picture. On a busy machine it could stay black.
- The wheel in Easl Desktop scrolls what is under the pointer from its first turn, also in a page that you never clicked, and the board only moves once you turn it again at the end. Up to eight pages in view run at once, so that they scroll and take a click without a wait.
- The scroll bars of notes, questions, and reviews in Easl Desktop can be dragged, also in a tile that is not selected, and a drag over a note's text selects it instead of moving the note.
- Easl Desktop on Linux needs no Mac beside it. Browser tiles run in a local Chrome or Chromium with a profile that lasts, `easl browser` works on them, and agents can prompt, read and measure through the app.
- Easl Desktop has a Work panel (H) with your asks, agents, pull requests, and any list that the commands in `~/.config/easl/work.json` on the board's host print.
- Easl Desktop has new menus. The button at the left end of the footer opens one short menu, with the rest a step away. Right-click menus have icons and submenus. The machine's name at the right end lists the boards that are open there and your other machines. Use the arrows, the start of a name, Enter and Esc in all of them; F10 opens the app's menu.
- Easl Desktop puts a ring and a bubble with the question on a terminal whose agent waits for you, at every zoom, and a pill at the edge of the board when it is out of view. Click either one to go there and answer. The Prompt shows the question too, and can answer it.
- Easl Desktop has themes, accents, fonts, text sizes and terminal colors in **Settings…** and in `settings.json`, and terminals start with the look of your Ghostty config.
- Easl Desktop has right-click menus, Edit Here, content zoom, and pictures of tiles. You can answer a question on its tile. A tile looks like itself at every zoom, text included, only smaller.
- A typing terminal in Easl Desktop on Linux and Windows gets every Ctrl+letter. Press Shift with it for the board's shortcut, such as Ctrl+Shift+P for Go to.
- Easl Desktop zooms what one tile holds with Ctrl+Alt+wheel over it (Cmd+Option on macOS), with `− 100% +` in its title bar, and with Ctrl+Alt+= and Ctrl+Alt+−, also while you type in it. On Linux and Windows, Chrome Text Size has no keys of its own any more.
- Text in an Easl Desktop terminal wraps anew when its tile or its zoom changes. The end of a line was cut off before, and stayed lost.
- A terminal that you also use in another app or window shows its whole screen in Easl Desktop, scaled to fill the tile. Before, old lines stayed in the middle of an agent's text. It takes the tile's own size once you type in it.
- The first key you press in such a terminal always reaches its program. Esc, Ctrl+C, a plain arrow or a letter like é was lost before.
- **Go to** (Ctrl+P or Cmd+P) in Easl Desktop finds everything in one field: what needs you, tiles, headings of notes, open boards, commands, symbols, and the files in the board's folder, also over SSH. `path:line` opens a file at that line, Ctrl+Enter (Cmd+Enter) opens it in a new tile, and the arrows show each tile before you go there. **Open File** is the same field for files, and lists a folder while you type its path.
- The history of a terminal in Easl Desktop is whole. A screenful of it was missing each time the app showed a terminal that had run before, and all of it once a program like vim ended that had been open by then.
- The keys of tiles in Easl Desktop are now those of the Mac app: Ctrl+W (Cmd+W) closes the selected tiles, Ctrl+N writes a note, and Ctrl+O opens a file. On Linux and Windows, add Shift for the first two from a terminal. New Board is Ctrl+Alt+N there and Ctrl+Option+Cmd+T on macOS. Close Board has no keys any more and asks first. Shortcuts that you changed stay.
- Closing a terminal in Easl Desktop asks first, and on Linux names the programs that end with it. A title bar has a cross to close its tile.
- A new terminal, note, page or file in Easl Desktop goes into the free space beside the selected tile, never on top of another one. A new terminal has the keys at once.
- Find in a Code tile in Easl Desktop (Ctrl+F, Cmd+F on macOS) marks every match, says which one you are at and how many there are, and starts with the text that you have selected.
- Double-click a title bar in Easl Desktop to see the tile at 100%, and again to go back. The middle button drags the board from anywhere.
- In Easl Desktop you type in a note right on its tile: click its text, or press Enter. It is saved when you leave it, lists go on with Enter, and a click ticks a task box. If an agent changes the note meanwhile, both texts stay and you pick one.
- Undo in Easl Desktop also takes back an answer to a question.
- Easl Desktop keeps every key that you type while a terminal attaches again or a long note is still read, and types them there once it is ready. A long text that a tool types into a busy window arrives whole.
- A Changes tile in Easl Desktop is now a review: a list of the files, line numbers, code colors, the words that changed in a line, files that fold, **Viewed** marks that the Mac app shares, and a filter. It follows the files as they change. Click a line's number to open the code there, select lines to stage or discard only those, and click the first line to compare with another branch or commit.
- `easl render`, `easl view.snapshot` and `easl agent.read --block` work with only Easl Desktop open. A render draws every tile but call graphs as the app does, also on a background tab. Pictures are made on Linux only, and `view.snapshot` needs this version of `easld` on the board's machine too.
- **Copy as Image** and **Save as PNG** in Easl Desktop draw the selection at twice its size, whatever the board's zoom, and no longer flash the window or ask the desktop for a screenshot.
- Easl Desktop installs on Linux without root, updates itself after it checks the checksum, opens one window per desktop, and starts with your last boards.
- Easl Desktop's Linux archive brings what boards on your machine need: `easld`, zmx, and the `easl` command. An `easld` or zmx of your own stays as it is.
- Easl Desktop steps to the next tile with Ctrl+Alt+H, J, K and L as with the arrows (Cmd+Option on macOS), also from inside a terminal, a page or a note, and slides there.
- In Easl Desktop, click an arrow to select it, drag its ends to aim it anew, and double-click it to write its label. Type right after you draw a shape or an arrow to write in it. Arrows and group frames follow a tile while you drag it, and lines are as thick as in the Mac app.
- Tab in Easl Desktop goes through the tiles of the board in reading order, and gives a terminal or a page the keys. The zoom keys keep the selected tile in view, and a click on the percentage in the footer opens the zoom levels.
- A terminal in Easl Desktop is called what its program calls it, or by its folder. An empty board offers a terminal, a note and a file.
- The label of an arrow in Easl Desktop keeps its place and its size on the board at every zoom, as in the Mac app. Before, it had one size on screen, moved as you zoomed, and was gone below 35%. A long label wraps instead of being cut off, and one between two tiles that are close together no longer goes missing.

## 0.4.0

- A tile bar above the composer steps through the board's tiles. It has one tick per tile: red when an agent needs you, yellow when the tile is marked, green when its agent has finished, blue while it works, and gray otherwise. Hover a tick to preview its tile, click it to fly there, or scroll over the bar to go through the tiles. Hyper-← and Hyper-→ (⌃⌥⇧⌘) do the same from the keyboard. After the last tile comes the first. The bar also has previous and next buttons, a button that switches between the whole board and one tile, and a zoom menu from 25% to 150%, which Hyper-↑ and Hyper-↓ step through. Double-clicking a group's title limits the bar and its shortcuts to that group's tiles until you leave the group with Esc or its name on the bar. **Hide Board Chrome** hides it. The composer has the same outlined panel as the tile bar and the drawing toolbar.
- The composer has a **To** line above the prompt, naming the terminals it goes to. **+ Add** lists the rest, a terminal's ✕ removes it, and clicking its name picks another in its place. The list shows the highlighted terminal's folder, status and screen. Hover a name on the line to preview it.
- A tile you step to, go to or zoom on (⌘=, ⌘-, ⌘0, the tile bar's zoom levels) is centered on the window instead of sitting above the middle.
- Boards with notes and web pages stay smooth while you pinch or pan past 100%: notes move as one picture and redraw when the board settles.
- Videos use floating playback controls, which avoids a layout loop when a video tile comes back into view.
