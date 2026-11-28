# LOVE2d-Monolith

One LÖVE window, several editors. Run with `love .` (LÖVE 11.5).

| Tool | Alt+ | What it is | Status |
|------|------|------------|--------|
| **Code** | 1 | `code/` editor core + `suite/glue.lua` | working: edit / save / tabs / lint / find + replace / project search / autocomplete / run + console |
| **Map**  | 2 | top-down **2D** voxel map editor (`map2d/`) | working, self-contained (no g3d, no drop-ins) |
| **UI**   | 3 | live previewer for the `ultimate_ui/` template's menus | working: runs the template's own screens + input |

`love . --tool=map` starts in another tool. Nothing needs to be dropped in: everything is in this folder.

Monolith **starts fullscreen** (borderless, desktop resolution). `F11` or `Alt+Enter` toggles it; `love . --windowed` starts windowed. The UI tool's FULLSCREEN setting follows the real window state.

## Projects
Monolith edits a **project**: a folder with a `main.lua` (a LÖVE game). Until you open one it edits itself.

| How | What |
|---|---|
| `Ctrl+Shift+O` | pick a recent project, or paste a folder path (a path that is a real project beats a fuzzy list match) |
| drop a folder on the window | opens it as the project |
| `love . --project=C:/games/mygame` | start on that project (`--project=none` edits Monolith itself) |
| (nothing) | the last opened project is reopened (list kept in `recent_projects.txt` in the save folder) |

Opening a project is refused while any tool has unsaved work. The window title shows the project name. Paths must be absolute. Code (Ctrl+P, save, error-jump, external-change reload) and the Map tool (`<project>/maps`, `<project>/levels`, created on first save) follow the project.

## Map tool (2D)
You look straight down at one layer (z) of a voxel map; the layers under it show through, darkened.
Maps live in `maps/*.lua` in the **same format as the g3d map editor** (`g3d-mapedit` v1), so the 3D
editor opens them and vice versa. `Export` copies the saved map into `levels/`.

**Starting a new map:** it begins with one plain grey **Default** tile type and a grey floor, plus a "Start here" card.
Everything else you make yourself:

| Button (right panel) | What it does |
|---|---|
| **+ New Tile Type** | opens a dialog: type a name, pick a colour (square + hue bar, quick-colour swatches, or `#rrggbb`), Create. Enter creates, Esc cancels. |
| **Edit tile** / **Solid** / **Sky colour** | rename + recolour the selected tile type / does it stop the play-test walker / background colour (same dialog) |
| **+ New Entity** (Entity / Select tools) | same dialog for a new kind of entity; it is selected afterwards, click the grid to place it |
| **Edit type** / **Delete type** | for entity types you made (a type with entities placed cannot be deleted; renaming updates the placed ones) |

Entity types you make are saved **in the map file** (`entity_types`), so they come back when you reopen it. The
built-in examples (`player_start`, `light`, `enemy_spawn`, ...) are still listed below yours. Old maps keep their own tile palettes.

| Keys | Action |
|------|--------|
| `1`-`7` | Pencil, Box, Paint, Pick, Entity, Select, Fill |
| LMB / RMB | place / erase (Pencil, Box, Fill). Entity tool: LMB place or drag, RMB delete, Shift = free placement |
| `Q` / `E`, `[` `]`, Shift+wheel | layer down / up |
| wheel | zoom at the cursor. MMB drag or Space+LMB: pan. `W A S D` / arrows: pan (Shift = faster) |
| `,` `.` / Ctrl+wheel / `I` | previous / next tile type / pick the tile under the cursor |
| `G` / `L` | grid / hide the layers below |
| `F` / `Home` | focus selection / fit the whole map |
| `R`, `Del` or `X`, `Ctrl+D` | rotate / delete / duplicate the selected entity |
| `Ctrl+Z`, `Ctrl+Y` | undo / redo |
| `Ctrl+S`, `Ctrl+Shift+S`, `Ctrl+O`, `Ctrl+N`, `Ctrl+G` | save / save as / open / new / export |
| `F5` | play-test: walk the map from `player_start` (WASD, solid blocks stop you); Esc returns |
| `F1` | in-editor help |

With the Entity and Select tools the right panel shows the entity types and an inspector (click a field to edit it).
Click-to-edit fields use the shell's one-line prompt. Switching tools never loses the open map.

## UI tool
Fullscreen preview of the `ultimate_ui` menus (main, pause, settings, keyboard, controller, other, texture
filter) driven by the template's own `menu_input`, so clicks, keyboard, rebinding and settings behave exactly
as in a game. `PLAY` shows an empty game screen (Esc = pause), `EXIT` returns to the previous tool.
`F5` reloads the template from disk, so you can edit `ultimate_ui/ui/*.lua` in the Code tool, switch here,
press F5. (Gamepad input is not forwarded yet.) `suite/paths.lua` still makes the template's old flat
`require("ultimate_ui.ui_state")` style resolve to `ultimate_ui/src/`.

## Code tool keys
Menus (top-left, or `Alt+F` / `Alt+E` / `Alt+R`; arrows + Enter, Left/Right switch menu, Esc closes):
**File** New `Ctrl+N` · Open... `Ctrl+O` · Save `Ctrl+S` · Save As... `Ctrl+Shift+S` (creates missing folders).
**Edit** Find `Ctrl+F` · Find Next `F3` · Replace `Ctrl+H` · Find in Files `Ctrl+Shift+F` · Go to Line `Ctrl+G` · Autocomplete `Ctrl+Space`.
**Run** Run Project `F5` · Restart `Ctrl+F5` · Stop `Shift+F5` · Show/Hide Panel ``Ctrl+` `` · Next Error/Result `F8`.

`Ctrl+P` open (fuzzy) · `Ctrl+W` close (twice to discard) · `Ctrl+E` jump to the file:line of an error on the clipboard ·
`Ctrl+PgUp/PgDn` switch file · `Ctrl+=` / `Ctrl+-` / `Ctrl+0` zoom · drop a file on the window to open it.
Everything else is `code/view.lua`'s keymap. Files are read/written with `io.open` on the real project path,
so it edits the project in place; CRLF files stay CRLF.

**Find / replace / search.** All three are smart-case: an all-lower-case needle ignores case, any capital matches case.
`Ctrl+H` asks what to find, then the replacement: Enter replaces **all** in the file (one undo), Shift+Enter replaces the
next match and keeps the prompt open. `Ctrl+Shift+F` searches every text file in the project (unsaved edits included) and
lists the hits in the **Search** tab of the bottom panel; click a line, or press `F8` / `Shift+F8`, to jump to it.

**Run + console.** `F5` saves your open files, then starts `love <project>` as a separate process. Its output
(stdout + stderr) streams into the **Console** tab. Lines like `main.lua:12: attempt to ...` are clickable and `F8`
jumps to the failing line; a toast tells you when the game reports its first error. `Shift+F5` stops it, `Ctrl+F5`
restarts it. Switching project stops the running game. Under the hood: `glue.startGame` writes a tiny launcher script
into the save folder and tails `run.log` there.

**Autocomplete.** Pops up after two letters, or after `.` / `:`; `Ctrl+Space` forces it. Sources: Lua keywords and standard
library, the LÖVE 11 API (`love.graphics.` -> its functions), names in your open files, and a background index of
the project's `.lua` files (so `player.` offers what you have written after `player.` elsewhere). Up/Down choose, `Tab`
accepts, `Enter` accepts only after you have used Up/Down (so it never swallows a plain newline), `Esc` closes. It stays
quiet inside strings and comments.

## Layout
```
main.lua            registers tools, forwards love.* callbacks to suite/shell
conf.lua            window settings
suite/shell.lua     tool bar, status bar, toasts, prompt, fault isolation, quit guard.  TOOL CONTRACT is at its top
suite/glue.lua      the LÖVE adapter: host / draw / fs / mods / clip stack / font, editorRoot vs projectRoot, recent projects
suite/prompt.lua    modal one-line input + fuzzy list (pure Lua)
suite/paths.lua     require() fix-up for ultimate_ui/src
suite/tools/*.lua   code, map, ui
code/               Buffer, Lexer, Errors, View, Workspace, Console, Search, Complete (pure Lua, no LÖVE)
map2d/              the 2D map editor (editor.lua) + the map format core (map, history, entities, surfaces, routes)
maps/  levels/      maps being edited / exported levels
ultimate_ui/        the UI template (one small change: FULLSCREEN defaults to ON and can mirror the shell, see other_settings.syncFullscreen)
tests/              test_code.lua, test_suite.lua (mock LÖVE), test_map2d.lua
```
Adding a tool = one file in `suite/tools/` + one `Shell.register(...)` line in `main.lua`.

## Tests
No LÖVE needed. From the project root (Linux/macOS/WSL; `texlua` works too):
`luajit tests/test_code.lua && luajit tests/test_suite.lua && luajit tests/test_map2d.lua`
(test_code 234 checks, test_suite 124, test_map2d 173. test_suite needs a POSIX shell: it runs the real run-game launcher against a fake `love`.)

## Known gaps / next
- Written and tested against a mock LÖVE; the Map tool was also run in real LÖVE 11.5 under Xvfb (screenshots checked). Real desktop fullscreen (F11, the default start) is untested: it needs a window manager.
- Map: no tile-type delete (it would renumber blocks); custom entity types have no props yet (name + colour only).
- Map: no 3D view or g3d; the 3D editor is a separate project and shares the file format. No palette delete (it would
  renumber blocks), no multi-select, no copy/paste of regions yet.
- Code: Run / Stop / Console, replace, project search and autocomplete are new and were only exercised against the mock tests (the Unix launcher is tested for real against a fake `love`; the Windows launcher - a PowerShell + .bat pair - has never been run). Not done yet: split view, a file tree, project-wide replace, console input, and a console that keeps tailing while another tool is active.
- Run: stdout/stderr of the game are captured, but stdout redirected to a file is block-buffered, so on macOS / Windows a game's `print` output (and, worse, a crash traceback while its error screen is still open) may only appear when the game exits. On Linux Monolith runs the game under `stdbuf` to avoid that; elsewhere put `io.stdout:setvbuf("no")` at the top of the game's main.lua.
- UI tool: no gamepad forwarding; no widget editor (use the template's own `love . --sandbox`, F11).
- Not tested on Windows or macOS; Cmd is treated as Ctrl.
- Nothing connects the tools to each other yet (e.g. open a map entity's script in Code).
- Projects outside Monolith's folder: file listing (Ctrl+P) shells out to `ls` / `dir` (cached 3 s) because `love.filesystem` cannot see other folders; external changes are detected by polling file contents. Untested on Windows (a console window may flash per listing).

## Open questions
- Should Run embed the game in the editor window or keep it a separate process (separate, for now)?
