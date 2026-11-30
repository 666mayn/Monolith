# MONOLITH-V0.0.5-ALPHA

One LÖVE window, several editors. Run with `love .` (LÖVE 11.5).

| Tool | Alt+ | What it is | Capabilities |
|------|------|------------|--------------|
| **Code** | 1 | `code/` editor core + `suite/glue.lua` | Edit, save, tabs, lint, find & replace, project search, autocomplete, run + console, file explorer sidebar |
| **Map**  | 2 | Top-down **2D** voxel map editor (`map2d/`) | Self-contained 2D layer editor compatible with the `g3d-mapedit` v1 `maps/*.lua` format, entity placement & custom types, play-test walker (`F5`), export to `levels/` |
| **UI**   | 3 | Full `ultimate_ui/` template & sandbox editor | Complete template demo, sandbox, `F1` help/state jump, **F11 edit mode** (text, colour/rainbow, font, shape, roundness, position, background), `Ctrl+E` / `Ctrl+Shift+E` export to `exports/` |

Start in a specific tool with `love . --tool=map`. Everything needed is included in the repository folder.

Monolith **starts fullscreen** (borderless, desktop resolution) with no dedicated fullscreen hotkey (`F11`, `F1`, and `Alt+Enter` are reserved for the active tool). Open Monolith settings via **MONOLITH** (top-right) or `Ctrl+,` to toggle Fullscreen, or launch with `love . --windowed`. The UI tool's `FULLSCREEN` setting mirrors the actual window state.

## Projects
Monolith edits a **project**—a folder containing a `main.lua`—and defaults to editing itself until another project is opened.

| How | What |
|---|---|
| `Ctrl+Shift+O` | Pick from recent projects or paste an absolute folder path (a valid project path takes precedence over a fuzzy match) |
| Drop a folder onto the window | Opens the dropped folder as the active project |
| `love . --project=C:/games/mygame` | Launches directly on that project (`--project=none` edits Monolith itself) |
| Default launch | Reopens the last project from `recent_projects.txt` in the save folder |

Opening a project requires absolute paths and is blocked while any tool has unsaved changes. The active project name appears in the window title, and both Code (`Ctrl+P`, save, error-jump, external-change reload) and Map (`<project>/maps`, `<project>/levels`, created on first save) track the open project.

## Map tool (2D)
View and edit a voxel map one layer (`z`) at a time looking straight down, with lower layers visible underneath and darkened. Maps are stored in `maps/*.lua` using the `g3d-mapedit` v1 format for interoperability with the 3D editor, and **Export** copies saved maps into `levels/`.

New maps start with a grey **Default** tile type, a grey floor, and a dismissible **Start here** card (**Options > Hints** disables all first-run tips; **Got it** hides it for the current session).

| Right-panel control | What it does |
|---|---|
| **+ New Tile Type** | Opens a dialog to enter a name and choose a colour (colour square + hue bar, swatches, or `#rrggbb`); `Enter` creates, `Esc` cancels |
| **Edit tile** / **Solid** / **Sky colour** | Opens the dialog to rename/recolour the selected tile type, toggle whether it blocks the play-test walker, or set the sky/background colour |
| **+ New Entity** (Entity / Select tools) | Creates a new entity type via dialog, selects it, and lets you click the grid to place instances |
| **Edit type** / **Delete type** | Edits or removes user-created entity types (renaming updates placed entities; types currently in use on the map cannot be deleted) |

Custom entity types persist inside the map file (`entity_types`) alongside built-in examples (`player_start`, `light`, `enemy_spawn`, etc.), while older maps preserve their own tile palettes.

| Keys | Action |
|------|--------|
| `1`–`7` | Switch between Pencil, Box, Paint, Pick, Entity, Select, and Fill tools |
| LMB / RMB | Place / erase (`Pencil`, `Box`, `Fill`); in `Entity` tool, LMB places or drags, RMB deletes, and `Shift` enables free placement |
| `Q` / `E`, `[` `]`, `Shift`+wheel | Move down / up a layer (`z`) |
| Wheel / MMB drag or `Space`+LMB / `WASD` or arrows | Zoom at cursor / pan view (`Shift` pans faster) |
| `,` `.` / `Ctrl`+wheel / `I` | Previous / next tile type / pick tile under cursor |
| `G` / `L` | Toggle grid / hide lower layers |
| `F` / `Home` | Focus selection / fit entire map |
| `R`, `Del` or `X`, `Ctrl+D` | Rotate, delete, or duplicate selected entity |
| `Ctrl+Z`, `Ctrl+Y` | Undo / redo |
| `Ctrl+S`, `Ctrl+Shift+S`, `Ctrl+O`, `Ctrl+N`, `Ctrl+G` | Save, Save As, Open, New, Export |
| `F5` | Play-test by walking the map from `player_start` with `WASD` (solid tiles block movement); `Esc` exits play-test |
| `F1` | In-editor help |

With `Entity` or `Select` active, the right panel lists entity types and provides a click-to-edit field inspector using the shell's one-line prompt. Switching tools preserves the open map.

## UI tool (full `ultimate_ui` editor)
Runs the `ultimate_ui` template's complete demo—menus, loading screen, HUD, game canvas, and Textures/CRT options—using the template's own input handling with its sandbox attached (matching standalone `love . --sandbox`).

| Key | What |
|---|---|
| `F1` / `` ` `` | Toggle help + state panel (`1`–`8` jump to screens) |
| `F11` | Toggle **edit mode**: click text/buttons to edit text, colour (or rainbow), font, shape, roundness, position, and background; `Ctrl+E` exports the current page and `Ctrl+Shift+E` exports all pages to `exports/` |
| `F2` `F3` `F4` | Window size / fake gamepad / event log |
| `F5` `F6` `F7` | Restart preview / auto-reload / loading-screen preview |
| `F8` `F9` `F10` `F12` | Reset saves + edits (press twice) / open save folder / hide overlay / take screenshot |

When no saved `F11` edits exist at preview startup and **Options > Hints** is On, a 3-page tip card appears in the top-left (page 1: `F1` widget menu, `F11` text edit, `F5` hot reload; page 2: `Ctrl+E` / `Ctrl+Shift+E` export; page 3: support assets such as backgrounds/sounds and `README.md`) with **BACK**, **NEXT**, and session-scoped **GOT IT** controls (`ultimate_ui/sandbox/tutorial.lua`). Keyboard shortcuts still pass through while the card is visible, and full sandbox details live in `ultimate_ui/sandbox/README.md`. Pressing `Esc` on the main menu or selecting `EXIT` returns to the previous tool, physical controllers are forwarded, `Alt+1..3` and `Ctrl+,` remain active, sandbox hooks wrap only the UI tool's callbacks, and `suite/paths.lua` maps legacy `ultimate_ui.ui_state` requires to `ultimate_ui/src/`.

## Explorer (Code tool sidebar)
The Code tool includes a collapsible left-hand file explorer dock.

| Section | Shows |
|---|---|
| `MY-PROJECT` (open project) | Foldable tree for `my_projects/<name>/`: click files to open, `*` indicates unsaved changes, active file highlighted. When no project is open, lists projects so clicking one opens it. |
| `EXPORTS (UI EDITOR)` | Lists files in `exports/` generated by `Ctrl+E` / `Ctrl+Shift+E`; clicking opens a file directly in Code where `Ctrl+S` saves changes back. |

Click folders or section headers to fold/unfold, scroll with the mouse wheel, drag the right border to resize, and toggle visibility with `Ctrl+B` or **View > Explorer**. Image, font, and sound assets appear greyed out and do not open in the editor. The tree auto-refreshes (including files created via Save As or UI export within ~1.5s) and restricts access to the open project and `exports/`.

## Code tool features & shortcuts
Top menus (**File**, **Edit**, **View**, **Run**, **Options**) can be clicked or opened via `Alt+F`, `Alt+E`, `Alt+R`, and `Alt+O` (navigate with arrow keys + `Enter` / `Left` / `Right`, close with `Esc`):

* **File:** New (`Ctrl+N`), Open... (`Ctrl+O`), Save (`Ctrl+S`), Save As... (`Ctrl+Shift+S`, creating missing parent directories as needed)
* **Edit:** Find (`Ctrl+F`), Find Next (`F3`), Replace (`Ctrl+H`), Find in Files (`Ctrl+Shift+F`), Go to Line (`Ctrl+G`), Autocomplete (`Ctrl+Space`)
* **View:** Explorer (`Ctrl+B`), Refresh Explorer, Show/Hide Panel
* **Run:** Run Project (`F5`), Restart (`Ctrl+F5`), Stop (`Shift+F5`), Show/Hide Panel (``Ctrl+` ``), Next Error/Result (`F8`)
* **Options (`Alt+O`):** Code Color, Suite Themes, Suite Font, Map Editor Font, Map Editor Themes, and **Hints** (`On` / `Off`, persisted in `monolith_code_options.txt` as `hints=on|off`, while session **Got it** dismissals are not saved)

Additional shortcuts include `Ctrl+P` (fuzzy file open), `Ctrl+W` (close tab; twice to discard unsaved changes), `Ctrl+E` (jump to `file:line` from an error on the clipboard), `Ctrl+PgUp/PgDn` (switch open files), `Ctrl+=` / `Ctrl+-` / `Ctrl+0` (zoom), and dragging a file onto the window to open it. Files are read and written directly via `io.open` on the real project path, preserving CRLF line endings.

* **Find, Replace & Project Search:** All three use smart-case matching (all-lowercase ignores case; any uppercase letter enforces case sensitivity). In `Ctrl+H`, `Enter` replaces all occurrences in the current file as a single undo step, while `Shift+Enter` replaces the next match and keeps the prompt open. `Ctrl+Shift+F` searches text files across the project (including unsaved buffers) and populates the **Search** tab in the bottom panel, where clicking an entry or pressing `F8` / `Shift+F8` jumps to the match.
* **Run & Console:** `F5` saves open files and launches `love <project>` as a separate process, streaming `stdout` and `stderr` into the **Console** tab. Clickable `file:line` error lines and `F8` jump to reported error locations, a toast notifies you on the first reported game error, `Ctrl+F5` restarts, `Shift+F5` stops, and switching projects stops any running game. Internally, `glue.startGame` writes a launcher script into the save folder and tails `run.log`.
* **Autocomplete:** Triggers automatically after two characters or after `.` / `:`, or manually with `Ctrl+Space`, drawing from Lua keywords/stdlib, LÖVE 11 APIs (such as `love.graphics.`), identifiers in open files, and a background index of `.lua` files in the project. Use `Up`/`Down` to select, `Tab` to accept, `Enter` to accept only after `Up`/`Down` navigation (preserving normal newlines), and `Esc` to dismiss; it does not trigger inside strings or comments.

## Project layout
```text
main.lua            registers tools, forwards love.* callbacks to suite/shell
conf.lua            window settings
suite/shell.lua     tool bar, status bar, toasts, prompt, fault isolation, quit guard (TOOL CONTRACT at top)
suite/glue.lua      LÖVE adapter: host, draw, fs, mods, clip stack, font, editorRoot vs projectRoot, recent projects
suite/prompt.lua    pure Lua modal one-line input + fuzzy list
suite/paths.lua     require() resolution fix-up for ultimate_ui/src
suite/tools/*.lua   code, map, ui tool integrations
code/               pure Lua Buffer, Lexer, Errors, View, Workspace, Console, Search, Complete
map2d/              2D map editor (editor.lua) + map core (map, history, entities, surfaces, routes)
maps/  levels/      edited maps and exported levels
ultimate_ui/        UI template + sandbox (`FULLSCREEN` defaults ON and supports `other_settings.syncFullscreen`)
tests/              test suites for code, suite (mock LÖVE), map2d, ui tool/tutorial, and code options
```

New tools can be added by creating a tool module under `suite/tools/` and registering it with `Shell.register(...)` in `main.lua`.

## Planned updates
* **Multi-Monitor support** is planned.
* **Map editor support for running raw file types from Tiled or similar formats** is coming before `0.1.0`.