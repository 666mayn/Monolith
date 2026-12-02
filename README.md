# Monolith

## Screenshots

Click any image to view it full size.

### Latest: tools in their own windows, on the demo project

Any tool can leave the main window and live in its own window on any monitor (see [Pop-out windows](#pop-out-windows-multi-monitor)). The three shots below are the demo project (`my_projects/demo_project/`) with **Code docked in the main window** and another tool popped out beside it. The faint contour lines behind the code are the Code tool's Background Waves.

**Map tool in its own window** while Code edits the level file it is drawing (`maps/demo_level.lua`)

![Code tool editing demo_level.lua with the Map tool popped out into its own window](reference_screenshots/DemoLevelCode-MultiWindowFeature.png)

*(v0.0.8)*

**UI tool in its own window, Keybinds page** while Code edits the page that draws it (`ultimate_ui/ui/keyboard_menu.lua`)

![Code tool editing keyboard_menu.lua with the UI tool popped out showing the Keyboard page](reference_screenshots/DemoKeybindsMenuCode-MultiWindowFeature.png)

*(v0.0.8)*

**UI tool in its own window, Settings page** while Code edits `ultimate_ui/ui/settings_menu.lua`

![Code tool editing settings_menu.lua with the UI tool popped out showing the Settings page](reference_screenshots/DemoSettingsMenuCode-MultiWindowFeature.png)

*(v0.0.8)*

*These are screenshots from a real LÖVE run of the pop-out feature. The code changes made in Patches 1 to 4 (see [Status and known gaps](#status-and-known-gaps)) have not been checked in a real LÖVE window yet.*

### Code tool

**Editing a project file**

![Code tool editing a project file](reference_screenshots/monolith_codesuite_codeedit_example.png)

*(v0.0.6-0.0.7)*

**Themes**

| Onyx (default) | Midnight | Graphite |
|:---:|:---:|:---:|
| ![Code tool, Onyx (default) theme](reference_screenshots/monolith_codingsuite_onyx_default.png) | ![Code tool, Midnight theme](reference_screenshots/monolith_codingsuite_midnight.png) | ![Code tool, Graphite theme](reference_screenshots/monolith_codingsuite_graphite.png) |

*(v0.0.6-0.0.7)*

| Ember | Forest | Plum |
|:---:|:---:|:---:|
| ![Code tool, Ember theme](reference_screenshots/monolith_codingsuite_ember.png) | ![Code tool, Forest theme](reference_screenshots/monolith_codingsuite_forest.png) | ![Code tool, Plum theme](reference_screenshots/monolith_codingsuite_plum.png) |

*(v0.0.6-0.0.7)*

### Map tool

Shown in the default Onyx theme. The Map tool follows the same six Suite themes as the Code tool (Options > Map Editor Themes).

![Map tool, Onyx (default) theme](reference_screenshots/monolith_mapsuite_onyx_default.png)

*(v0.0.6-0.0.7)*

### UI tool

| Main menu | Settings menu | Keybinds menu |
|:---:|:---:|:---:|
| ![UI tool, main menu](reference_screenshots/monolith_uisuite_mainmenu.png) | ![UI tool, settings menu](reference_screenshots/monolith_uisuite_settingsmenu.png) | ![UI tool, keybinds menu](reference_screenshots/monolith_uisuite_keybindsmenu.png) |

*(v0.0.6-0.0.7)*

---

# MONOLITH-V0.0.8-ALPHA (Patch 4)

One LÖVE window, four tools. Run with `love .` (LÖVE 11.5).

**Where this version stands:** v0.0.8 is an audit release (Patch 1 bug audit, Patch 2 modularization, Patch 3 garbage-collection measuring, Patch 4 audit follow-up). It makes saving, building and running safer and bounds memory use, and it adds no new tools. The headless test suite passes (23 test files, 0 failures), but **none of the Patch 1 to 4 changes have been run in a real LÖVE window yet**, so v0.0.8 is not yet called audited. The open items are listed under [Status and known gaps](#status-and-known-gaps).

| Tool | Alt+ | What it is | Capabilities |
|------|------|------------|--------------|
| **Code** | 1 | `code/` editor core + `suite/glue.lua` | Edit, save, tabs, lint, find & replace, project search, autocomplete, run + console, file explorer sidebar, New Project |
| **Map**  | 2 | Top-down **2D** voxel map editor (`map2d/`) | Self-contained 2D layer editor compatible with the `g3d-mapedit` v1 `maps/*.lua` format, entity placement & custom types, play-test walker (`F5`), export to `levels/` |
| **UI**   | 3 | Full `ultimate_ui/` template & sandbox editor | Complete template demo, sandbox, `F1` help/state jump, **F11 edit mode**, `Ctrl+E` / `Ctrl+Shift+E` export (written straight into the open project, with a backup copy) |
| **Build** | 4 | `.love` packer (`suite/build.lua`) | Packs the open project into a clean `<name>.love` using an allowlist; Monolith itself is never included |

Start in a specific tool with `love . --tool=code|map|ui|build`. Everything needed is included in the repository folder.

Monolith **starts fullscreen** (borderless, desktop resolution) with no dedicated fullscreen hotkey (`F11`, `F1`, and `Alt+Enter` are reserved for the active tool). Open Monolith settings via **MONOLITH** (top-right) or `Ctrl+,` to toggle Fullscreen, or launch with `love . --windowed`. The UI tool's `FULLSCREEN` setting mirrors the actual window state. Tool windows (below) never start fullscreen.

## Pop-out windows (multi-monitor)
Any tool can leave the main window and live in its own window, on any monitor. LÖVE 11 has one window per process, so each tool window is a second instance of Monolith started with `--md-child=<tool>` and synced to the main window over `127.0.0.1` (`suite/popout.lua`, on top of `libs/multidisplay/`). A window only ever runs the tool it owns.

| How | What |
|---|---|
| `Alt+W` | Pop the active tool out into its own window, or bring it back |
| Window icon on a tool tab | Same, for that tool |
| Middle-click a tool tab | Same, for that tool |
| **MONOLITH** settings (`Ctrl+,`) | **Pop out / Bring back the active tool**, **Dock all windows**, **Reopen windows on start** |
| In a tool window: `Alt+W`, the X, or closing the window | Returns the tool to the main window |

* While a tool is away, its tab in the main window shows "`<tool>` is in its own window" with **Bring back** and **Focus** buttons.
* Code and Map carry their state across (open files, cursors and unsaved text; the map being edited, camera and layer); the UI tool restarts its preview from its saved session file. A tool that cannot carry its state is refused a pop-out (with a toast) while it holds unsaved work, so nothing is lost.
* The open project, unsaved-work markers, theme and option changes, hint dismissals and the quit warning are shared by every window. Opening a project is blocked while a tool in **any** window has unsaved project work, and **Build** refuses to pack while a tool in any window does.
* If a tool window's process dies, the main window takes the tool back. Closing the main window closes the tool windows.
* Window positions and which tools were open are remembered in `monolith-windows.dat` in LÖVE's save folder.
* If no socket library is available the feature switches itself off and nothing else changes.

**Verification status:** the bridge is tested over real local sockets inside one process (`tests/test_popout.lua`), and `tests/test_shell_popout.lua` covers the shell's own gating (unsaved-work reporting, refusals, `Alt+W` routing, quit guard, settings rows) but not the window-spawning paths. Real second processes, docking, a killed tool window and an unsaved Code edit surviving the round trip were checked by hand in LÖVE under a virtual display **before the Patch 1 to 4 audit changes, and that hand check has not been repeated since**. Patch 3's profile only fakes the launch (open, then cancel, 900 times: no memory growth); it does not open a real second window. **Not yet checked:** a real multi-monitor setup, Windows / macOS launching, and clicking the tab icon, `Alt+W` and the settings rows with a real mouse and keyboard.

## Background Waves (Code only)
A faint, slowly drifting contour-line pattern sits behind the Code editor's text (`suite/wavebg.lua`). It is drawn by the GPU: a shader renders anti-aliased lines into a half-resolution canvas (about 30 times a second) that is stretched and tinted with the active Suite Theme accent, so it blends with every theme. The Map, UI and Build tools never touch it, and nothing runs while another tool is active.
**Code > Options > Background Waves**: Off / Subtle (default) / Medium (saved as `waves=` in `monolith_code_options.txt`). If the shader cannot be built the pattern silently stays off.

## VSync and Frame Limit
**Code > Options > VSync / Frame Limit** (saved as `vsync=` / `framelimit=` in `monolith_code_options.txt`; `suite/framerate.lua`).

* **VSync On** (default): the display paces the window and Frame Limit is greyed out.
* **VSync Off**: Monolith paces itself to the **Frame Limit**: 60, 144, 240, 360 or 500 fps. There is no unlimited setting, and anything unreadable in the options file becomes On / 60.
* If the display refuses a VSync change, the Frame Limit keeps the speed capped and a toast says so.
* Limits above 60 are only checked against the mock clock so far; a real high-refresh monitor has not been tried.

## Projects
A **project** is a folder inside Monolith's own `my_projects/` folder (`my_projects/<name>/`). Everything the editor does to a game happens inside the open project. Monolith **starts with no project open** and does not reopen the last one.

| How | What |
|---|---|
| **File > New Project...** (`Ctrl+Shift+N` in Code) | Asks for a name and creates an **empty** folder, then opens it. Names: letters, numbers, spaces, `-` and `_`, up to 48 characters, starting with a letter or number. There is no starter template: use `Ctrl+N` then **Save As** (it suggests `main.lua`) to make the first file |
| `Ctrl+Shift+O` (any tool) | Pick an **existing** project from the fuzzy list. Only listed projects can be opened; typing a path does nothing |
| **File > Open...** / `Ctrl+O` (Code) | Pick a project, then one of its files |
| `Ctrl+P` (Code) | Fuzzy-open a file of the open project |
| **File > Save As...** | Pick any project (not just the open one), then a file name; missing folders are created and the project switches to it |
| Drop a folder onto the window | Opens it, but only if it is one of the folders in `my_projects/` |
| `love . --project=<name>` | Launches with that project open (the folder name, not a path). An unknown name shows an error toast and starts with no project |
| **File > Show Projects Folder** | Opens `my_projects/` in your file manager |

Opening or switching projects is blocked while a tool has unsaved work that belongs to the open project. The window title shows `Monolith - <tool> - <project>`. Projects are plain folders; Monolith keeps no hidden project database.

### Demo project: Gem Run
`my_projects/demo_project/` is a small, complete game (collect the gems, dodge the guards and slimes) so you can try every tool without creating a project of your own: open it with `Ctrl+Shift+O`, then open `main.lua`, whose header comment is a five minute tour. `main.lua` is the app shell and `game.lua` the world. The level is `maps/demo_level.lua`, made in the Map tool and read by the game at run time, so saving a change in the Map tool and pressing `Ctrl+F5` in Code changes the game. In the map, `enemy_spawn` with `enemy = guard` patrols the `waypoint`s whose `route` is `patrol` (in `order`), any other enemy type wanders, and `pickup` entities are the gems. Setting `BREAK_ON_PURPOSE` in `main.lua` makes the game crash on purpose so you can try the Console's error jump. The game draws no UI of its own: the main menu, pause menu, Settings, HUD (gems / score / lives / time) and the end-of-run page are all the project's own copy of the `ultimate_ui` template in `ultimate_ui/`, and PLAY starts the run immediately. The pages in `ultimate_ui/ui/` are plain exports, so editing them in the UI tool (`F11`, `Ctrl+Shift+E`) and restarting the game (`Ctrl+F5`) changes the demo; the end-of-run page, `ultimate_ui/ui/result_screen.lua`, is edited by hand. Everything in it is a normal, editable project; to get the original back, copy the folder again from your download. **Untested in a real LÖVE window so far:** its logic, map reading, and `main.lua` driven through the real `ultimate_ui` template (menus, HUD, pause, end-of-run, input) are covered by `tests/test_demo_project.lua` against the mock `love`, but nobody has played it yet.

### One shared project state
`suite/project.lua` is the single source of truth that Code, Map, UI and Build all read. `Project.get()` returns:

| Field | Value |
|---|---|
| `loaded` / `sandbox` | project open / no project (fallback) |
| `name` | project name, or `[no project]` |
| `root_path` | the project's folder (fallback: Monolith's own folder) |
| `maps_dir`, `levels_dir` | `<root>/maps`, `<root>/levels` |
| `ui_dir` | `<root>/ultimate_ui/ui` (where UI exports land) |
| `assets_dir` | `<root>/assets` |
| `backup_dir` | `<Monolith>/ultimate_ui/exports` (always Monolith's own folder) |
| `config` | parsed `conf.lua`: title, width, height, version, identity (shown in the Build tool) |

**No project open:** nothing breaks. The Map tool works on Monolith's own `maps/` and `levels/` (only those two data folders are writable this way), and the UI editor still writes its backup copies. Code cannot edit anything without a project, and Monolith's source is never editable from inside Monolith.

## Saving, building and running safely (v0.0.8 audit)
What Patches 1 to 4 changed in behaviour you can see or rely on. Every item has a test in `tests/` (`test_patch1.lua` to `test_patch4.lua`, `test_build.lua`, `test_shell_popout.lua`); none has been run in a real LÖVE window yet.

| Area | Behaviour |
|---|---|
| **Saves are atomic** | Every write goes to `<file>.monolith-tmp`, is size-checked, then renamed over the original. If anything fails the original stays as it was, and a save onto a **folder** fails instead of replacing it |
| **Bad bodies are refused** | A save of non-text (nil / number / table) is refused with a message instead of throwing, including for CRLF files, exports and Map files |
| **Failed Save As** | The document keeps its old path and modified flag until the write has worked |
| **Run after a failed save** | `Run` saves all open files first and **refuses to launch** if any save failed, so you never run a stale copy of the game |
| **Build output folder** | Must be absolute and contain no `..`, and may not be inside Monolith's own folders except `build/` and `my_projects/`. Paths are normalised before that rule is checked (`//`, `/./`, trailing `/.` and backslashes are collapsed), so `/root//suite` cannot slip past. A sibling folder that merely shares a prefix (`/root/suite-backups`) is allowed. Checked when you choose it and again at build time |
| **Windows reserved names** | `con`, `nul`, `com1`...`com9`, `lpt1`...`lpt9`, `conin$`, `conout$`, the superscript `COM`/`LPT` variants, and names with spaces before the dot (`con .lua`) are refused in project names and project file paths. Ordinary names like `console.lua` and `com10.lua` still work. **Paper test only: Windows has not been tried on a real machine** |
| **Run / Stop** | The game's pid is dropped once its exit line is read, so Stop cannot kill a recycled pid. Junk jobs and pids below 2 are refused |
| **Quit / switch / Build guard** | A tool that crashed while holding unsaved work is still counted as unsaved, so the quit guard, project switch and Build do not forget it |

**Memory bounds** (so long sessions stay flat):

| What | Cap |
|---|---|
| Undo history (per buffer) | 5000 steps **and** 16 MB of held text (`Buffer.UNDO_MAX_STEPS`, `Buffer.UNDO_MAX_BYTES`). When over a cap, the oldest **whole undo group** is dropped, never half of one, and never the newest group, so one `Ctrl+Z` always reverts a grouped edit completely |
| Console | 2000 lines |
| Game output read per poll | 64 KB, cut at a line boundary (`Runner.MAX_READ_BYTES`); a game that spams output is read over several polls |
| Autocomplete scan cache | last 8 texts **and** 2 MB of text in total (`Complete.SCAN_CACHE_MAX_BYTES`); one text larger than that is not cached |

## Map tool (2D)
View and edit a voxel map one layer (`z`) at a time looking straight down, with lower layers visible underneath and darkened. Maps are stored in `maps/*.lua` using the `g3d-mapedit` v1 format for interoperability with the 3D editor, and **Export** (`Ctrl+G`) copies saved maps into `levels/`.

**Where files go:** with a project open, maps are read from and saved to `<project>/maps` and exported to `<project>/levels` (created on first save). The editor opens the project's first map, or a blank map if it has none. With no project open it starts blank and uses Monolith's own `maps/` and `levels/`. Switching projects reloads the Map tool for the new project, but a never-saved new map travels with you. Dropping a map `.lua` file only works for files inside `my_projects/`.

New maps start with a grey **Default** tile type, a grey floor, and a dismissible **Start here** card (**Options > Hints** disables all first-run tips; **Got it** hides it for the current session).

| Right-panel control | What it does |
|---|---|
| **+ New Tile Type** | Opens a dialog to enter a name and choose a colour (colour square + hue bar, swatches, or `#rrggbb`); `Enter` creates, `Esc` cancels |
| **Edit tile** / **Solid** / **Sky colour** | Opens the dialog to rename/recolour the selected tile type, toggle whether it blocks the play-test walker, or set the sky/background colour |
| **+ New Entity** (Entity / Select tools) | Creates a new entity type via dialog, selects it, and lets you click the grid to place instances |
| **Edit type** / **Delete type** | Edits or removes user-created entity types (renaming updates placed entities; types currently in use on the map cannot be deleted) |

Custom entity types persist inside the map file (`entity_types`) alongside built-in examples (`player_start`, `light`, `enemy_spawn`, etc.), while older maps (`maps/demo.lua`, `maps/test_room.lua`) keep their own tile palettes. Tile types cannot be deleted yet.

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
Runs the `ultimate_ui` template's complete demo (menus, loading screen, HUD, game canvas, and Textures/CRT options) using the template's own input handling with its sandbox attached (matching standalone `love . --sandbox`). **It always previews Monolith's own `ultimate_ui/`, not the open project's menus.**

| Key | What |
|---|---|
| `F1` / `` ` `` | Toggle help + state panel (`1`–`8` jump to screens) |
| `F11` | Toggle **edit mode**: click text/buttons to edit text, colour (or rainbow), font, shape, roundness, position, and background |
| `Ctrl+E` / `Ctrl+Shift+E` | Export the current page / every page (see below) |
| `F2` `F3` `F4` | Window size / fake gamepad / event log |
| `F5` `F6` `F7` | Restart preview / auto-reload / loading-screen preview |
| `F8` `F9` `F10` `F12` | Reset saves + edits (press twice) / open save folder / hide overlay / take screenshot |

### Exports are a dual write
Every export file is written **twice**:

1. **Into the open project**, at the same relative path the template expects, e.g. `my_projects/<name>/ultimate_ui/ui/main_menu.lua`. This is the drop-in install: nothing to copy by hand. Edited text pages export as one file, `ultimate_ui/ui/page_texts.lua`.
2. **A backup copy** in `<Monolith>/ultimate_ui/exports/`, using the same layout (e.g. `ultimate_ui/exports/ultimate_ui/ui/main_menu.lua`).

With **no project open** only the backup is written. If a write next to `main.lua` fails, the backup falls back to the save folder (`F9` opens it). After every export the Code explorer refreshes, so the file is visible immediately. The status bar shows whether exports go to `<project> + backup` or `backup only (no project)`.

When no saved `F11` edits exist at preview startup and **Options > Hints** is On, a 3-page tip card appears in the top-left with **BACK**, **NEXT**, and session-scoped **GOT IT** controls (`ultimate_ui/sandbox/tutorial.lua`; wording in `PAGES`). Page 1: `F1` widget menu, `F11` text edit, `F5` hot reload. Page 2: `Ctrl+E` / `Ctrl+Shift+E` export. Page 3: support assets (backgrounds, sounds) and `README.md`. Keyboard shortcuts still pass through while the card is visible, and full sandbox details live in `ultimate_ui/sandbox/README.md`.

Pressing `Esc` on the main menu or selecting `EXIT` returns to the previous tool, physical controllers are forwarded, `Alt+1..4` and `Ctrl+,` remain active, sandbox hooks wrap only the UI tool's callbacks, and `suite/paths.lua` maps legacy `ultimate_ui.ui_state` requires to `ultimate_ui/src/`.

## Build tool (`.love` packer)
Switch with `Alt+4` (or **Run > Build .love...** in Code). It packs the open project into `<name>.love`, which is a plain ZIP with `main.lua` at its root. Run the result with `love MyGame.love`, or fuse it with the LÖVE executable for a standalone build.

| Key / button | Action |
|---|---|
| `B` / `Enter` | Build the `.love` |
| `R` / `F5` | Rescan the project |
| `O` | Choose the output folder (absolute path; empty = back to the default) |
| `C` | Copy the output path to the clipboard |
| Mouse wheel | Scroll the lists |

The screen shows the project name, the `conf.lua` summary (title, window size, LÖVE version), the output path, **what will be packed** (counts by kind and per top-level folder), and **what is left out and why**. After a build it reports the file count and archive size plus any warnings.

**Output folder:** by default `<Monolith>/build/<project>/` (already in `.gitignore`). A folder chosen with `O` is remembered per project in `monolith_build.txt` in the save folder. It must be absolute, contain no `..`, and cannot be inside Monolith's own folders (only `build/` and `my_projects/` are allowed there); it is checked again at build time. The file name is the project name with unsafe characters replaced by `_`.

**Unsaved work blocks the build.** The packer reads files from disk, so save in Code and Map first.

### What goes in (allowlist)
A file is packed only if it is something a running LÖVE game can use. Everything else is never looked at, so nothing needs to be listed to keep it out.

| Packed | Rule |
|---|---|
| `main.lua` (required) and `conf.lua` | At the project root |
| Code | any `.lua` file, anywhere (game code, `maps/`, `levels/`, `ultimate_ui/ui/`) |
| Assets | images (`png jpg jpeg bmp tga dds`), sound/music (`ogg wav mp3 flac xm mod it s3m`), video (`ogv`), fonts (`ttf otf fnt ttc`), shaders (`glsl frag vert`), **inside a folder** |
| Data | `json csv tsv txt dat xml`, **inside a folder** |
| Licences | `LICENSE`, `COPYING` and similar, any extension |

Left out: root-level non-code files (put an image in `assets/` to ship it), `README.md`, anything hidden (a name starting with `.`, such as `.git`), logs, archives, and unknown file types. These folders are refused outright even though their `.lua` files would pass: `ultimate_ui/sandbox/`, `ultimate_ui/exports/`, `exports/`, `tests/`, `test/`, `build/`, `builds/`, `dist/`, `my_projects/`, `node_modules/`. A folder that is Monolith itself (has `suite/shell.lua`) is refused entirely.

### Checks
* The build fails if there is no `main.lua`, or if `main.lua` or `conf.lua` has a Lua syntax error. A syntax error in any other `.lua` file is a warning.
* A missing `conf.lua` is a warning (LÖVE will use its defaults).
* `main.lua` / `conf.lua` that `require` Monolith's `suite/` or mention `ultimate_ui/sandbox` get a warning, since those are not packed (guard sandbox use with `UI.hasSandbox()`).
* The archive is read back and its CRC checked before anything is written, so a broken `.love` is never left behind.
* Limits: 20,000 files, 16 folder levels. Entries are stored without compression (`suite/zip.lua`, pure Lua).

## Explorer (Code tool sidebar)
The Code tool includes a collapsible left-hand file explorer dock.

| Section | Shows |
|---|---|
| `<PROJECT NAME>` (open project) | Foldable tree of `my_projects/<name>/`: click files to open, `*` indicates unsaved changes, active file highlighted. An empty project shows a hint (`Ctrl+N`, then Save As). |
| `MY_PROJECTS` (no project open) | Lists every project; clicking one opens it |
| `EXPORTS (UI EDITOR)` | Lists the **backup copies** in `ultimate_ui/exports/`. Clicking opens a file in Code, and `Ctrl+S` saves it back to the backup folder only. The project's own copy is in the project tree above |

Click folders or section headers to fold/unfold, scroll with the mouse wheel, drag the right border to resize, and toggle visibility with `Ctrl+B` or **View > Explorer**. Image, font, and sound assets appear greyed out and do not open in the editor. Hidden entries (names starting with `.`, except `.gitignore`) and `.git`, `node_modules`, `build`, `dist`, `.idea` and `.vscode` are not shown. The tree auto-refreshes (about every 1.5s, on project change, and after UI exports) and is limited to the open project and the backup exports folder. Rename, delete and new-folder are not implemented.

## Code tool features & shortcuts
Top menus (**File**, **Edit**, **View**, **Run**, **Options**) can be clicked or opened via `Alt+F`, `Alt+E`, `Alt+R`, and `Alt+O` (navigate with arrow keys + `Enter` / `Left` / `Right`, close with `Esc`):

* **File:** New File (`Ctrl+N`), New Project... (`Ctrl+Shift+N`), Open... (`Ctrl+O`), Save (`Ctrl+S`), Save As... (`Ctrl+Shift+S`), Show Projects Folder
* **Edit:** Find (`Ctrl+F`), Find Next (`F3`), Replace (`Ctrl+H`), Find in Files (`Ctrl+Shift+F`), Go to Line (`Ctrl+G`), Autocomplete (`Ctrl+Space`)
* **View:** Explorer (`Ctrl+B`), Refresh Explorer, Show/Hide Panel
* **Run:** Run Project (`F5`), Restart (`Ctrl+F5`), Stop (`Shift+F5`), Show/Hide Panel (``Ctrl+` ``), Next Error/Result (`F8`), Build .love... (`Alt+4`)
* **Options (`Alt+O`):** Code Color, Suite Themes, Suite Font, Map Editor Font, Suite Font Size, Map Editor Themes, **Hints** (`On` / `Off`, persisted in `monolith_code_options.txt` as `hints=on|off`, while session **Got it** dismissals are not saved), **VSync** and **Frame Limit** (see above)

Additional shortcuts include `Ctrl+P` (fuzzy file open in the open project), `Ctrl+W` (close tab; twice to discard unsaved changes), `Ctrl+E` (jump to `file:line` from an error on the clipboard), `Ctrl+PgUp/PgDn` (switch open files), `Ctrl+=` / `Ctrl+-` / `Ctrl+0` (zoom), and dragging a file onto the window to open it (only files inside `my_projects/`). Files are read and written directly via `io.open` on the real project path, preserving CRLF line endings, and external changes are picked up about once a second.

* **Scrollbar:** a plain vertical bar on the far right edge of the editor. Drag the thumb, or click the track to jump there; the mouse wheel still works as before. The track and thumb are mixed from the active theme's own background and text colors (brighter on hover, brighter again while dragging), so they match every Suite theme, and a theme can override them with `scrollTrack`, `scrollThumb`, `scrollThumbHover` and `scrollThumbActive`. The text never runs underneath the bar, and the thumb only appears when the file is longer than the window.
* **Find, Replace & Project Search:** All three use smart-case matching (all-lowercase ignores case; any uppercase letter enforces case sensitivity). In `Ctrl+H`, `Enter` replaces all occurrences in the current file as a single undo step, while `Shift+Enter` replaces the next match and keeps the prompt open. `Ctrl+Shift+F` searches text files across the project (including unsaved buffers) and populates the **Search** tab in the bottom panel, where clicking an entry or pressing `F8` / `Shift+F8` jumps to the match.
* **Run & Console:** `F5` saves open files and launches `love <project>` as a separate process, streaming `stdout` and `stderr` into the **Console** tab. It needs an open project with a `main.lua`. Clickable `file:line` error lines and `F8` jump to reported error locations, a toast notifies you on the first reported game error, `Ctrl+F5` restarts, `Shift+F5` stops, and switching projects stops any running game. Internally, `glue.startGame` writes a launcher script into the save folder (PowerShell + `.bat` on Windows, `sh` elsewhere) and tails `run.log`.
* **Autocomplete:** Triggers automatically after two characters or after `.` / `:`, or manually with `Ctrl+Space`, drawing from Lua keywords/stdlib, LÖVE 11 APIs (such as `love.graphics.`), identifiers in open files, and a background index of `.lua` files in the project. Use `Up`/`Down` to select, `Tab` to accept, `Enter` to accept only after `Up`/`Down` navigation (preserving normal newlines), and `Esc` to dismiss; it does not trigger inside strings or comments.

## Sounds (Code and Map tools)
Five short sounds in `assets/` give the Code and Map tools some feedback. They are wired in `suite/sfx.lua`; the UI tool and `ultimate_ui/` keep their own sounds and never use these.

| File | Plays when |
|---|---|
| `typing_clicks.ogg` | a character is typed in the Code editor, or in a prompt opened from the Code / Map tool (Save As, Find, tile / entity dialogs, field inspector) |
| `backspacing_clicks.ogg` | Backspace removes something in the Code editor, or is pressed in one of those prompts |
| `syntax_error_save.ogg` | a file is saved in Code but has a syntax error (plays instead of `filesave.ogg`) |
| `filesave.ogg` | a file is saved in Code, a map is saved, or a map is exported to `levels/` |
| `delete_close_error.ogg` | a Code tab is closed, a Map entity or custom entity type is deleted, or either tool shows an error toast (including "unsaved changes" warnings and failed saves) |
| `hintdismiss.ogg` | **Got it** is pressed on the Map tool's Start here card |

Typing and backspace each use a single voice at normal pitch: every keystroke interrupts the previous click and restarts the sound from the beginning. A missing file or no audio device just means silence. There is no Options toggle yet; set `sfx.enabled = false` (or `sfx.volume`) in `suite/sfx.lua` to mute or change the level.

## Typical workflow
1. **Code:** `Ctrl+Shift+N` to create a project, `Ctrl+N` then `Ctrl+Shift+S` to save `main.lua` (and `conf.lua`), `F5` to run it.
2. **Map:** `Alt+2`, build a map, `Ctrl+S` (to `<project>/maps`) and `Ctrl+G` (to `<project>/levels`).
3. **UI:** `Alt+3`, `F11` to edit, `Ctrl+Shift+E` to export. The files land in `<project>/ultimate_ui/ui/`.
4. **Build:** save everything, `Alt+4`, check the packed / left-out lists, `B`. Your game is in `build/<project>/<project>.love`.

## Tests and measuring
Plain Lua, no LÖVE needed: every test runs against a mock `love` and a real temp folder. From the Monolith folder (Linux / macOS; the tests use `/tmp` and `ls`):

```text
for f in tests/test_*.lua; do echo "== $f"; luajit "$f" | tail -3; done
```

Any Lua 5.1 to 5.4 interpreter works. **Patch 4's results (23 files, 0 failed) were produced with Lua 5.3**, not LuaJIT, which is what LÖVE runs. `tests/test_popout.lua` and `tests/test_shell_popout.lua` need the `socket` (LuaSocket) library. `test_demo_project.lua` prints a few "startup check could not run" warnings because the mock `love` lacks `filesystem.remove`, `getVersion` and `isFused`; those are expected, not failures.

`tools/profile_gc.lua` is a measuring tool, not a test: `lua tools/profile_gc.lua [frames] [where] [nowave]` runs each tool's real update and draw loop against a mock `love` and reports KB allocated per frame and live memory before / after a long run (`where` adds the top allocation sites; `nowave` turns the wave background off). Patch 4 measured, among other things: wave background on, pop-out open / cancel cycles (launch faked), a game printing 3000 and then 20000 console lines, 21 crashing runs, a tool throwing every frame, and a 9000-frame soak. **Nothing climbed**: live memory stayed flat in every case except typing, where it grows by the typed text and its undo history. The numbers are in `Dev-Notes.txt`. What the mock cannot show: GPU cost (the shader and canvas of the wave background), LÖVE's own allocations and real frame-time hitches. **No `collectgarbage` pause / step setting has been changed**, and none will be until a real LÖVE session shows hitches.

## Status and known gaps
**Not yet verified in a real LÖVE window (this is the main open item for v0.0.8):**
* Everything from Patches 1 to 4: Save and Save As (including a failing one), Run / Stop with the real `love` executable, choosing and building to an output folder (including paths with `//` and `/./`), CRLF files, and the pop-out and dock paths after the audit changes.
* The Project, Build and dual-write export features were written and checked against the mock-LÖVE tests only.
* The Gem Run demo project's logic, map reading and menus are covered by `tests/test_demo_project.lua`, but nobody has played it.
* The wave background's real GPU cost.

**Platforms:**
* Developed and run on Windows and Linux; macOS is untested (`Cmd` is treated as `Ctrl`).
* The Windows reserved-name rules are a paper test. The Windows run launcher is unproven, and run output can arrive buffered on some platforms.
* Pop-out windows: not checked on a real multi-monitor setup or on Windows / macOS launching.
* Frame limits above 60 fps have only been checked against the mock clock; a real high-refresh monitor has not been tried.
* Shell-outs remain for folder creation (`os.execute`) and for the Run launcher / Stop (`taskkill`, `kill`), which can flash a console on Windows.

**Testing and performance:**
* Test results and the memory profile come from Lua 5.3 and a mock `love`, not LuaJIT in a real window. Sizes will differ under LuaJIT; where the churn is should not.
* The Map tool still allocates about 31 KB per frame while idle (its hit-test tables are rebuilt each frame), the largest steady churn measured. A game that spams roughly 1 MB of output costs about 360 KB per frame while it does. Neither has shown a problem yet because there is no real frame-time data.
* `Console` shifts up to 2000 entries for every new line once it is full (CPU, not garbage).

**Features and design not done:**
* The UI tool previews Monolith's own `ultimate_ui/`, not the open project's menus.
* No project rename, delete, or new-folder; no split view; no project-settings view for `conf.lua`; no new-project template.
* Map: layers are still z-based; no tile-type delete, multi-select, or region copy/paste; custom entity types have no props.
* Tools do not talk to each other yet (no entity-to-script jump, no asset browser).
* Modularization (Patch 2) covered only the game launcher (`suite/runner.lua`) and the Code options (`suite/tools/code/options.lua`). `suite/shell.lua`, the rest of `suite/tools/code.lua`, the font and hint code in `suite/glue.lua` and `code/buffer.lua` are deliberately still large single files.

## Project layout
```text
main.lua            registers tools, forwards love.* callbacks to suite/shell
conf.lua            window settings (tool windows: not fullscreen, no console)
suite/shell.lua     tool bar, status bar, toasts, prompt, settings menu, project switching, pop-out windows, fault isolation, quit guard (TOOL CONTRACT at top)
suite/popout.lua    pop-out bridge: host / tool-window sockets, snapshots, dirty flags, project sync, remote calls, window layout file
suite/framerate.lua VSync + Frame Limit pacer and Monolith's own love.run
suite/wavebg.lua    Background Waves (Code tool): shader + half-resolution canvas
libs/multidisplay/  multi-display library (dock, layout, sync, spawn); licence in licenses/LICENSE-multidisplay
suite/glue.lua      LÖVE adapter: host, draw, fs, mods, clip stack, font, my_projects access, exports + build helpers (run launcher delegates to suite/runner.lua)
suite/runner.lua    standalone game launcher: start / stop / tail a `love <folder>` process (contract at the top of the file)
suite/project.lua   the one active-project table (paths, conf.lua, file access, UI export mirror) with the no-project fallback
suite/build.lua     .love packer core: allowlist rules, scan, checks, build
suite/zip.lua       pure Lua ZIP writer + checking reader
suite/explorer.lua  Code tool file explorer sidebar
suite/themes.lua    Suite and Map Editor colour themes
suite/prompt.lua    pure Lua modal one-line input + fuzzy list
suite/sfx.lua       Code / Map tool sounds (loads the .ogg files from assets/)
suite/paths.lua     require() resolution fix-up for ultimate_ui/src
suite/fonts/        bundled UI font
suite/tools/*.lua   code, map, ui, build tool integrations
tools/profile_gc.lua  measuring tool (not a test): KB allocated per frame per tool, live memory over a long run, top allocation sites, plus the Patch-4 runs (wave on, pop-out cycles, game console output, crashes, soak): `lua tools/profile_gc.lua 300 [where] [nowave]`
tests/              headless test files (mock LÖVE); see Tests and measuring
Dev-Notes.txt       patch plan and the DONE notes for Patches 1 to 4, with the profile numbers
suite/tools/code/   pieces of the Code tool split out of code.lua: options.lua (themes, colors, fonts, VSync, waves, saved options)
code/               pure Lua Buffer, Lexer, Errors, View, Workspace, Console, Search, Complete
map2d/              2D map editor (editor.lua) + map core (map, history, entities, surfaces, routes, raycast)
ultimate_ui/        UI template + sandbox (`FULLSCREEN` defaults ON and supports `other_settings.syncFullscreen`); exports/ holds backup copies
assets/             Monolith's own sound effects (see Sounds)
my_projects/        your projects (one folder each)
maps/  levels/      Monolith's own maps and exported levels (the no-project fallback)
exports/            sample UI-editor exports shipped with the repository
reference_screenshots/  the images used by this README
build/              default .love output (git-ignored)
tests/              test suites (see below)
```

New tools can be added by creating a tool module under `suite/tools/` and registering it with `Shell.register(...)` in `main.lua`.

## Tests
Run from the repository folder with no LÖVE installed (mock `love`): `texlua tests/test_<name>.lua` (`luajit` also works). Last run:

| Suite | Result |
|---|---|
| `test_code`, `test_code_explorer`, `test_explorer`, `test_map2d`, `test_build` | all pass (284, 5, 46, 181, 136) |
| `test_demo_project` | all pass (94) |
| `test_framerate` | all pass (161) |
| `test_code_framerate_menu` | all pass (57) |
| `test_shell_popout` | all pass (35); shell-side pop-out gating, no process is started |
| `test_popout` | all pass (112); uses real local sockets, so it needs LuaSocket (`texlua` has it) |
| `test_sfx` | all pass (17) |
| `test_patch3` | all pass (36); Patch-3 garbage collection: trimmed code behaves exactly like the old code, undo-text cap, open/close and project-switch memory flat, per-frame allocation ceilings |
| `test_patch2` | all pass (46); Patch-2 modularization: contracts of suite/runner.lua and suite/tools/code/options.lua, glue/code facades still delegate |
| `test_patch1` | all pass (69); Patch-1 audit: atomic writes, path/folder guards, Save As state, build output folder, run-stop pid, workspace |
| `test_ui_tool` | all pass (24) |
| `test_ui_editor`, `test_ui_pages`, `test_ui_shape`, `test_ui_selection_visibility` | all pass |
| `test_code_options` | 87 pass, **4 fail** (default font size / theme-flyout expectations are out of date; same 4 fail on the unpatched code) |
| `test_ui_tutorial` | 39 pass, **2 fail** (expects older page 1 wording; see `PAGES` in `tutorial.lua`) |
| `test_suite` | **stale**: its mock still assumes the old open-any-folder project model, so many project/fs checks fail and it stops at line 335 |

## Planned updates
* Automated tests for the parts of pop-out windows that start or draw a second window (tab icon, placeholder, docking) and a real multi-process test.
* **Map editor support for running raw file types from Tiled or similar formats** is coming before `0.1.0`.
* Make the UI tool project-aware (preview the open project's own menus), a new-project template, and file rename/delete in the explorer.
