# LOVE2d-Monolith

One LÖVE window, several editors. Run with `love .` (LÖVE 11.5).

| Tool | Alt+ | What it is | Status |
|------|------|------------|--------|
| **Code** | 1 | `code/` editor core + `suite/glue.lua` | working: edit / save / tabs / lint / find / error-jump |
| **Map**  | 2 | top-down **2D** voxel map editor (`map2d/`) | working, self-contained (no g3d, no drop-ins) |
| **UI**   | 3 | live previewer for the `ultimate_ui/` template's menus | working: runs the template's own screens + input |

`love . --tool=map` starts in another tool. Nothing needs to be dropped in: everything is in this folder.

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

| Keys | Action |
|------|--------|
| `1`-`7` | Pencil, Box, Paint, Pick, Entity, Select, Fill |
| LMB / RMB | place / erase (Pencil, Box, Fill). Entity tool: LMB place or drag, RMB delete, Shift = free placement |
| `Q` / `E`, `[` `]`, Shift+wheel | layer down / up |
| wheel | zoom at the cursor. MMB drag or Space+LMB: pan. `W A S D` / arrows: pan (Shift = faster) |
| `,` `.` / Ctrl+wheel / `I` | previous / next block type / pick the block under the cursor |
| `G` / `L` | grid / hide the layers below |
| `F` / `Home` | focus selection / fit the whole map |
| `R`, `Del` or `X`, `Ctrl+D` | rotate / delete / duplicate the selected entity |
| `Ctrl+Z`, `Ctrl+Y` | undo / redo |
| `Ctrl+S`, `Ctrl+Shift+S`, `Ctrl+O`, `Ctrl+N`, `Ctrl+G` | save / save as / open / new / export |
| `F5` | play-test: walk the map from `player_start` (WASD, solid blocks stop you); Esc returns |
| `F1` | in-editor help |

The right panel is the block palette (click a type; Colour / Name / Solid / + New / Sky edit it) or, with the
Entity and Select tools, the entity types and an inspector (click a field to edit it). Click-to-edit fields
use the shell's one-line prompt. Switching tools never loses the open map.

## UI tool
Fullscreen preview of the `ultimate_ui` menus (main, pause, settings, keyboard, controller, other, texture
filter) driven by the template's own `menu_input`, so clicks, keyboard, rebinding and settings behave exactly
as in a game. `PLAY` shows an empty game screen (Esc = pause), `EXIT` returns to the previous tool.
`F5` reloads the template from disk, so you can edit `ultimate_ui/ui/*.lua` in the Code tool, switch here,
press F5. (Gamepad input is not forwarded yet.) `suite/paths.lua` still makes the template's old flat
`require("ultimate_ui.ui_state")` style resolve to `ultimate_ui/src/`.

## Code tool keys
`File` menu (top-left, or `Alt+F`; arrows + Enter, Esc closes): **New** `Ctrl+N` · **Open...** `Ctrl+O` · **Save** `Ctrl+S` · **Save As...** `Ctrl+Shift+S`. Save As creates missing folders.

`Ctrl+P` open (fuzzy) · `Ctrl+N` new · `Ctrl+W` close (twice to discard) · `Ctrl+S` save · `Ctrl+Shift+S` save as ·
`Ctrl+F` find (Enter / Shift+Enter) · `F3` · `Ctrl+G` go to line · `Ctrl+E` jump to the file:line of an error on the clipboard ·
`Ctrl+PgUp/PgDn` switch file · `Ctrl+=` / `Ctrl+-` / `Ctrl+0` zoom · drop a file on the window to open it.
Everything else is `code/view.lua`'s keymap. Files are read/written with `io.open` on the real project path,
so it edits the project in place; CRLF files stay CRLF.

## Layout
```
main.lua            registers tools, forwards love.* callbacks to suite/shell
conf.lua            window settings
suite/shell.lua     tool bar, status bar, toasts, prompt, fault isolation, quit guard.  TOOL CONTRACT is at its top
suite/glue.lua      the LÖVE adapter: host / draw / fs / mods / clip stack / font, editorRoot vs projectRoot, recent projects
suite/prompt.lua    modal one-line input + fuzzy list (pure Lua)
suite/paths.lua     require() fix-up for ultimate_ui/src
suite/tools/*.lua   code, map, ui
code/               Buffer, Lexer, Errors, View, Workspace (pure Lua, no LÖVE)
map2d/              the 2D map editor (editor.lua) + the map format core (map, history, entities, surfaces, routes)
maps/  levels/      maps being edited / exported levels
ultimate_ui/        the UI template (untouched)
tests/              test_code.lua, test_suite.lua (mock LÖVE), test_map2d.lua
```
Adding a tool = one file in `suite/tools/` + one `Shell.register(...)` line in `main.lua`.

## Tests
No LÖVE needed. From the project root (Linux/macOS/WSL; `texlua` works too):
`luajit tests/test_code.lua && luajit tests/test_suite.lua && luajit tests/test_map2d.lua`
(test_code 173 checks, test_suite 72, test_map2d 115.)

## Known gaps / next
- Written and tested against a mock LÖVE; run `love .` once to confirm the look and feel (layout, fonts, colours).
- Map: no 3D view or g3d; the 3D editor is a separate project and shares the file format. No palette delete (it would
  renumber blocks), no multi-select, no copy/paste of regions yet.
- No "run project" (F5) or console panel in Code yet. Autocomplete and replace are not wired (Buffer has `replaceAll`).
- UI tool: no gamepad forwarding; no widget editor (use the template's own `love . --sandbox`, F11).
- Not tested on Windows or macOS; Cmd is treated as Ctrl.
- Nothing connects the tools to each other yet (e.g. open a map entity's script in Code).
- Projects outside Monolith's folder: file listing (Ctrl+P) shells out to `ls` / `dir` (cached 3 s) because `love.filesystem` cannot see other folders; external changes are detected by polling file contents. Untested on Windows (a console window may flash per listing).

## Open questions
- Run Project (F5 in Code) + a console panel.
