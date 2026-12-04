# Monolith

One LÖVE window, six tools (plus pop-out Updater): a code editor, a 2D map editor, a UI editor, a `.love` packer, a local Ollama AI Assistant, and a Tool Installer. Run with `love .` (LÖVE 11.5).

## Contents

- [Screenshots](#screenshots)
- [Monolith v0.0.9-alpha](#monolith-v009-alpha)
- [Platform support](#platform-support)
- [Pop-out windows](#pop-out-windows-multi-monitor)
- [Background Waves](#background-waves-code-only) and [VSync / Frame Limit](#vsync-and-frame-limit)
- [Projects](#projects)
- [Map tool](#map-tool-2d), [UI tool](#ui-tool-full-ultimate_ui-editor), [Build tool](#build-tool-love-packer), [AI Assistant](#ai-assistant-local-ollama-reviewer), [Explorer](#explorer-code-tool-sidebar), [Code tool](#code-tool-features--shortcuts), [Hot reload](#hot-reload-running-games), [Sounds](#sounds-code-and-map-tools)
- [Typical workflow](#typical-workflow)
- [Saving, building and running safely](#saving-building-and-running-safely-v008-audit)
- [Tests and measuring](#tests-and-measuring)
- [Development log (v0.0.9)](#development-log-v009)
- [Development log (v0.0.8)](#development-log-v008)
- [Status and known gaps](#status-and-known-gaps)
- [Project layout](#project-layout)
- [Planned updates](#planned-updates)
- [Dev scope ideas (exploratory)](#dev-scope-ideas-exploratory)

---

## Screenshots

Click any image to view it full size. Shown in **end-to-end production order** from writing code to shipping and extending Monolith:

### 1. Code Editor with Hot Reload (`1 Code`, `Alt+1`)
Editing project files with live EmmyLua / LÖVE2D autocomplete, signature hints, `F12` Go-to-Definition, `TOOLS` Explorer access, and live hot reload (`F5`).

![Code editor with hot reload](reference_screenshots/codeeditorwithhotreload.png)

*(v0.0.8–0.0.9)*

### 2. 2D Map Editor (`2 Map`, `Alt+2`)
Painting multi-layer tile maps and placing entities in `maps/*.lua` for the open project.

![2D Map editor](reference_screenshots/mapeditor2dversion.png)

*(v0.0.8–0.0.9)*

### 3. UI Editor with Hot Reload (`3 UI`, `Alt+3`)
Live-editing and exporting `ultimate_ui` menus, keybinds, and HUDs straight into the project with hot reload.

![UI editor with hot reload](reference_screenshots/uieditorwithhotreload.png)

*(v0.0.8–0.0.9)*

### 4. Local AI Ollama Tool — Running Audit (`5 AI Assistant`, `Alt+5`)
*(0.0.9 New Feature)* — Select a file, sends it function by function to your Ollama agent, neatly tucks a text file with "-Audit" with each individual audit result available for you, function by function.

![AI Assistant running function audit](reference_screenshots/aiauditingollamatool_loadingaudit.png)

### 5. Local AI Ollama Tool — Finished Audit & Safe Patching (`5 AI Assistant`, `Alt+5`)
*(0.0.9 New Feature)* — Audit complete with context cleared immediately after reply, ready for syntax-checked `Apply Patch` so you stay in control of your project... even then, you are safe to check it's work and decide to file>save your file or file>save as if you'd like to name it a work in progress or a review marked file... ALL neatly inside my_projects/ in Monolith root.

![AI Assistant finished audit](reference_screenshots/aiauditingollamatool_finishedaudit.png)

### 6. `.love` Packer (`4 Build`, `Alt+4`)
Packaging the tested project into a clean `.love` archive... Monolith itself and demo/tester folders are obviously excluded from packing, it only packs your current project!

![Build tool .love packer](reference_screenshots/lovepackertool.png)

*(v0.0.8–0.0.9)*

### 7. Curated & Community Tool Installer (`6 Tool Installer`, `Alt+6`)
*(0.0.9 New Feature)* — Browsing `666mayn` (`[tested]`) and `awesome-love2d` (`[experimental]`), toggling verification tags, preventing double-installs with `[INSTALLED]`, and auto-building + wiring suites via `suite/tool_suite_template.lua` and `suite/tool_grabber.lua`.

![Tool Installer](reference_screenshots/toolinstaller.png)

### 8. Monolith Updater Pop-Out (`MONOLITH > Updates` / `Open Updater`)
*(0.0.9 New Feature)* — Launching the pop-out Monolith Updater directly from the Tool Installer, featuring coupled `release.txt` patch notes, running-folder file diffing, custom-build guard, `INSTALL & RESTART`, and opt-in Early Access (`shell` branch) for tinkerers.

![Tool Installer with Monolith Updater popped out](reference_screenshots/toolinstaller_monolithupdateropen.png)

---

# Monolith v0.0.9-alpha

**Where this version stands:** v0.0.9 builds on the v0.0.8 audit + hot reload foundation with:
- **Local AI Ollama Tool (`Alt+5`):** A stateless, single-function reviewer (`ai/chunker.lua` + `suite/tools/ai.lua`) with syntax-checked patching and line limits so you stay in control of your project.
- **Tool Installer, Auto-UI Suite Template & Lua Hook Wirer (`Alt+6`):** Pulls `666mayn` (`[tested]`) and `awesome-love2d` (`[experimental]`) listings, extracts clean library folders/files, auto-builds a Shell-compliant UI suite (`suite/tool_suite_template.lua`), and wires `Shell.register(...)` hooks (`suite/tool_grabber.lua`).
- **Monolith Updater (`MONOLITH > Updates`):** Compares the running Monolith folder against `666mayn/Monolith`, reads coupled `release.txt` patch notes, prompts on custom builds, installs selected files or full updates, restarts cleanly via `suite/restarter.lua`, and includes an opt-in **Early Access (`shell` branch)** mode for tinkerers.
- **Dev Mode & `tools/` Greenlisting:** `tools/` is accessible by default in the Code Explorer, while `Options > Dev Mode` gates `MONOLITH (DEV)` (`dev:` root access) for editing Monolith itself and integrating further tools.
- **EmmyLua / LÖVE2D Tooling (`1 Code`):** Typed completion, live signature hints, and `F12` Go-to-Definition.

The headless test suite passes (**32 test files, 0 failures** under LuaJIT), and live full-suite testing is confirmed on both platforms:
- Windows 11 LIVE tested full suite: **PASS**
- Linux LIVE tested full suite: **PASS**

*(Tested on Ryzen 5 5600X / 32 GB DDR4-3600 CL16 / 16 GB GPU running `qwen2.5-coder:14b` via local Ollama: Monolith RAM usage is very low, Ollama stays 100% GPU-offloaded at ~66% VRAM with ~6–7 GB headroom and no RAM context spill, CPU 1% lows stay ≤80% at ~63.3 °C, and AI auditing, live hot reload, and the Updater all passed live.)*

| Tool | Alt+ | What it is | Capabilities |
|------|------|------------|--------------|
| **Code** | 1 | `code/` editor core + `suite/glue.lua` | Edit, save, tabs, lint, find & replace, project search, EmmyLua + LÖVE2D autocomplete/signatures/`F12`, run + console, file explorer sidebar (`TOOLS` + optional `MONOLITH (DEV)`), New Project |
| **Map**  | 2 | Top-down **2D** voxel map editor (`map2d/`) | Self-contained 2D layer editor compatible with the `g3d-mapedit` v1 `maps/*.lua` format, entity placement & custom types, play-test walker (`F5`), export to `levels/` |
| **UI**   | 3 | Full `ultimate_ui/` template & sandbox editor | Complete template demo, sandbox, `F1` help/state jump, **F11 edit mode**, `Ctrl+E` / `Ctrl+Shift+E` export (written straight into the open project, with a backup copy) |
| **Build** | 4 | `.love` packer (`suite/build.lua`) | Packs the open project into a clean `<name>.love` using an allowlist; Monolith itself and dev/test folders (`tests/`, `ai_tests/`, `exports/`) are never included |
| **AI Assistant** | 5 | Local HTTP Ollama hook (`ai/` + `suite/tools/ai.lua`) | Indexes functions with `ai/chunker.lua`, sends one function (or a line-limited checkbox selection) at a time in a background `love.thread`, clears context immediately after each reply, and syntax-checks patches (`Apply Patch`) |
| **Tool Installer** | 6 | Curated & community installer (`suite/tools/tool_installer.lua`) | Browses `666mayn` (`[tested]`) & `awesome-love2d` (`[experimental]`), toggles tags, extracts library-only folders, auto-builds UI suites (`suite/tool_suite_template.lua`), wires hooks (`suite/tool_grabber.lua`), and scans `tools/` |

*(Plus **Updater**, pop-out only via `MONOLITH > Updates`.)*

Start in a specific tool with `love . --tool=code|map|ui|build|ai|tool_installer`. Everything needed is included in the repository folder.

Monolith **starts fullscreen** (borderless, desktop resolution) with no dedicated fullscreen hotkey (`F11`, `F1`, and `Alt+Enter` are reserved for the active tool). Open Monolith settings via **MONOLITH** (top-right) or `Ctrl+,` to toggle Fullscreen, or launch with `love . --windowed`. The UI tool's `FULLSCREEN` setting mirrors the actual window state. Tool windows (below) never start fullscreen.

## Platform support

| Platform | v0.0.9 status |
|---|---|
| **Linux** | Supported. LIVE tested full suite: **PASS**. |
| **Windows** | Supported. Windows 11 LIVE tested full suite: **PASS**. |
| **macOS** | **Not officially supported yet.** It may run, but it is untested (`Cmd` is treated as `Ctrl`) and bugs there are not being chased for now. Official macOS support is planned for beyond v0.1.0, and may land around v0.1.3 (a goal, not a promise; see [Dev scope ideas](#dev-scope-ideas-exploratory)). |

**Release testing:** Both **Linux** and **Windows 11** live full-suite passes are complete with no known bugs in the pipeline. With core v0.0.9 features verified, the v0.0.9–v0.1.0 scope is locked to **stability, GC/CPU optimization, and modularization—no new features**.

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
* Resizing a tool window by its border is not smooth (LÖVE / SDL limitation, also in a bare LÖVE window); see [Status and known gaps](#status-and-known-gaps).

**Verification status:** the bridge is tested over real local sockets inside one process (`tests/test_popout.lua`), and `tests/test_shell_popout.lua` covers the shell's own gating (unsaved-work reporting, refusals, `Alt+W` routing, quit guard, settings rows) but not the window-spawning paths. Real second processes, docking, a killed tool window and an unsaved Code edit surviving the round trip have been exercised by hand in LÖVE, and pop-out windows run well in v0.0.8 testing. The memory profile only fakes the launch (open, then cancel, 900 times: no memory growth), so it is a headless check, not a stand-in for those hand runs. Tested on Linux and Windows; macOS is not officially supported yet (see [Platform support](#platform-support)).

## Background Waves (Code only)

A faint, slowly drifting contour-line pattern sits behind the Code editor's text (`suite/wavebg.lua`). It is drawn by the GPU: a shader renders anti-aliased lines into a half-resolution canvas (about 30 times a second) that is stretched and tinted with the active Suite Theme accent, so it blends with every theme. The Map, UI and Build tools never touch it, and nothing runs while another tool is active.

**Code > Options > Background Waves**: Off / Subtle (default) / Medium (saved as `waves=` in `monolith_code_options.txt`). If the shader cannot be built the pattern silently stays off.

## VSync and Frame Limit

**Code > Options > VSync / Frame Limit** (saved as `vsync=` / `framelimit=` in `monolith_code_options.txt`; `suite/framerate.lua`).

* **VSync On** (default): the display paces the window and Frame Limit is greyed out.
* **VSync Off**: Monolith paces itself to the **Frame Limit**: 60, 144, 240, 360 or 500 fps. There is no unlimited setting, and anything unreadable in the options file becomes On / 60.
* If the display refuses a VSync change, the Frame Limit keeps the speed capped and a toast says so.
* The automated tests check limits above 60 against a mock clock only; the real feel on a high-refresh monitor depends on your display.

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

`my_projects/demo_project/` is a small, complete game (collect the gems, dodge the guards and slimes) so you can try every tool without creating a project of your own: open it with `Ctrl+Shift+O`, then open `main.lua`, whose header comment is a five minute tour. `main.lua` is the app shell and `game.lua` the world. The level is `maps/demo_level.lua`, made in the Map tool and read by the game at run time, so saving a change in the Map tool and pressing `Ctrl+F5` in Code changes the game. In the map, `enemy_spawn` with `enemy = guard` patrols the `waypoint`s whose `route` is `patrol` (in `order`), any other enemy type wanders, and `pickup` entities are the gems. Setting `BREAK_ON_PURPOSE` in `main.lua` makes the game crash on purpose so you can try the Console's error jump.

The game draws no UI of its own: the main menu, pause menu, Settings, HUD (gems / score / lives / time) and the end-of-run page are all the project's own copy of the `ultimate_ui` template in `ultimate_ui/`, and PLAY starts the run immediately. The pages in `ultimate_ui/ui/` are plain exports, so editing them in the UI tool (`F11`, `Ctrl+Shift+E`) and restarting the game (`Ctrl+F5`) changes the demo; the end-of-run page, `ultimate_ui/ui/result_screen.lua`, is edited by hand. Everything in it is a normal, editable project; to get the original back, copy the folder again from your download.

Its logic, map reading, and `main.lua` driven through the real `ultimate_ui` template (menus, HUD, pause, end-of-run, input) are also covered by `tests/test_demo_project.lua` against a mock `love`.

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
* **Options (`Alt+O`):** Code Color, Suite Themes, Suite Font, Map Editor Font, Suite Font Size, Map Editor Themes, **Hints** (`On` / `Off`, persisted in `monolith_code_options.txt` as `hints=on|off`, while session **Got it** dismissals are not saved), **VSync** and **Frame Limit** (see above), **Background Waves**, **Sound FX** (`On` / `Off`, see [Sounds](#sounds-code-and-map-tools))

Additional shortcuts include `Ctrl+P` (fuzzy file open in the open project), `Ctrl+W` (close tab; twice to discard unsaved changes), `Ctrl+E` (jump to `file:line` from an error on the clipboard), `Ctrl+PgUp/PgDn` (switch open files), `Ctrl+=` / `Ctrl+-` / `Ctrl+0` (zoom), and dragging a file onto the window to open it (only files inside `my_projects/`). Files are read and written directly via `io.open` on the real project path, preserving CRLF line endings, and external changes are picked up about once a second.

* **Scrollbar:** a plain vertical bar on the far right edge of the editor. Drag the thumb, or click the track to jump there; the mouse wheel still works as before. The track and thumb are mixed from the active theme's own background and text colors (brighter on hover, brighter again while dragging), so they match every Suite theme, and a theme can override them with `scrollTrack`, `scrollThumb`, `scrollThumbHover` and `scrollThumbActive`. The text never runs underneath the bar, and the thumb only appears when the file is longer than the window.
* **Find, Replace & Project Search:** All three use smart-case matching (all-lowercase ignores case; any uppercase letter enforces case sensitivity). In `Ctrl+H`, `Enter` replaces all occurrences in the current file as a single undo step, while `Shift+Enter` replaces the next match and keeps the prompt open. `Ctrl+Shift+F` searches text files across the project (including unsaved buffers) and populates the **Search** tab in the bottom panel, where clicking an entry or pressing `F8` / `Shift+F8` jumps to the match.
* **Run & Console:** `F5` saves open files and launches `love <project>` as a separate process, streaming `stdout` and `stderr` into the **Console** tab. It needs an open project with a `main.lua`. Clickable `file:line` error lines and `F8` jump to reported error locations, a toast notifies you on the first reported game error, `Ctrl+F5` restarts, `Shift+F5` stops, and switching projects stops any running game. Internally, `glue.startGame` writes a launcher script into the save folder (PowerShell + `.bat` on Windows, `sh` elsewhere) and tails `run.log`.
* **Autocomplete:** Triggers automatically after two characters or after `.` / `:`, or manually with `Ctrl+Space`, drawing from Lua keywords/stdlib, LÖVE 11 APIs (such as `love.graphics.`), identifiers in open files, and a background index of `.lua` files in the project. Use `Up`/`Down` to select, `Tab` to accept, `Enter` to accept only after `Up`/`Down` navigation (preserving normal newlines), and `Esc` to dismiss; it does not trigger inside strings or comments.

## Hot reload (running games)

Press `F5` in the Code tool, edit and save a `.lua` file, and the **running game picks up the change without restarting, and its state survives**: the player keeps their position, the score keeps counting, only the code changes. This is the main reason to run a game from Monolith instead of a bare `love .`.

It is done by `libs/hotagent.lua`, a single file with no dependencies that lives **inside the game process**, not in Monolith. Monolith only switches it on and shows its output.

### Turning it on

* **From Monolith:** `F5` (Run Project) starts the game with the environment variable `MONOLITH_HOT=1`, which is what wakes the agent. **Run > Hot Reload On / Off** (default **On**) controls this; a change applies on the next run.
* **The agent stays in Monolith.** `hotagent.lua` is never copied into a project, so it cannot be edited, moved or deleted by accident. Run points the game at Monolith's own `libs/` folder through the `LUA_PATH` environment variable, so `require("hotagent")` finds it there. **New projects** (`Ctrl+Shift+N`) get a `main.lua` whose first line is `pcall(require, "hotagent")`; the demo project has that line too.
* **Your own project:** nothing to copy. Make this the **first line** of `main.lua`, before anything else is required:

```lua
pcall(require, "hotagent")
```

* **Loaded from Monolith's `libs/`, confirmed on Windows:** the Run launcher puts Monolith's `libs/` folder on the game's `LUA_PATH` (Windows `.bat` and Linux/macOS `sh` alike). Live-confirmed on Windows in a real LÖVE window (`[hot] hot reload is on` in the Console); the Linux pass is part of the pre-merge testing.
* **Off unless asked for:** without `MONOLITH_HOT=1`, a `--hot` argument (`love . --hot`), a global `HOTAGENT = true`, or a `require("hotagent").start()` call, the file does nothing at all (no hooks, no file watching). The line is safe to leave in a shipped game: the agent is not packed with it, so `pcall` simply fails and nothing happens.
* **Needs** `debug.upvaluejoin`, which LuaJIT (what LÖVE ships) has. Without it the agent prints a note and stays off.

### Hot reload in action

![Code editor with hot reload](reference_screenshots/codeeditorwithhotreload.png)

*(v0.0.8–0.0.9)*

![UI editor with hot reload](reference_screenshots/uieditorwithhotreload.png)

*(v0.0.8–0.0.9)*

### What happens when you save

1. **Watching.** On start the agent scans the project folder for `.lua` files (up to 12 folders deep; dot-folders, `.git`, `node_modules`, `build` and `exports` are skipped) and prints `[hot] hot reload is on (watching N files, version ...)`. Every **0.25 s** it compares each file's modified time and size. A changed file must then stay unchanged for **0.12 s** before it is used, so a half-written save is skipped. Files saved in the last 3 s are also compared by content (two saves in the same second with the same size look identical to the file system). The folder is rescanned every 2 s, so new files are found.
2. **Compile first.** The new source is compiled and its top level is run with `pcall`. If either fails (a syntax error, or an error at the top level), **nothing changes**: the old code keeps running (see Errors below).
3. **Merge into the existing module.** A module you already `require`d is re-run, and the result is merged **into the module table that is already in memory**, not swapped for a new one. Every file holding `local Player = require("player")` therefore sees the new functions at once. Nested tables are merged the same way, and metatables are followed.
4. **State is kept by one rule: untouched means take the edit, touched means keep.** For a module-level local (`local score`, `local enemies = {}`) and for a plain field of the module table, the agent compares the current value with what the old source defined. If the game changed it at runtime, the runtime value stays. If it is still what the source said, it takes your edited value (`local SPEED = 200` becomes 300 on save). Keys you deleted from the source are removed if the game never touched them.
5. **`main.lua` reloads too.** `love.update`, `love.draw` and the other callbacks are swapped for the new ones, and their locals are carried over the same way. **`love.load` is not run again.**
6. **Hooks.** After a module reloads, its own `on_hot_reload(self)` is called if it has one, then `hot.onReload(name, path)`.

The agent sits in front of your love callbacks (`load`, `update`, `draw`, keyboard, mouse, touch, gamepad, joystick, `resize`, `focus`, `filedropped` and the rest) by placing small wrappers on the `love` table. Your own functions are called through them, so they can be swapped and so an error inside one can be caught.

### Errors

* **Syntax error, or an error in a file's top level:** the **old code keeps running**. A red banner in the game window reads `could not reload <file> (old code still running)` with the first line of the message. It goes away when that file next reloads cleanly.
* **Runtime error inside a love callback:** the game **pauses** (no more `update`, `draw` or input callbacks) and a red banner shows `error in love.<callback> - game paused. Save a fix to resume.` plus the message. Nothing crashes and the **game state is kept**. The next successful reload resumes the game and prints `[hot] resumed`. If the error was in `draw`, the graphics state is reset first so the banner draws cleanly.
* **Success:** a short green `reloaded <file>` notice shows for about 2 s.
* **Console:** everything is printed to stdout as `[hot] ...` lines, followed by the raw `file.lua:12: message` or traceback. The Code tool's Console turns those into click targets, and `F8` jumps to them like any other game error. Output is unbuffered, so lines arrive at once.

### Limits (every hot-swap system has these)

* **Top-level side effects run again.** A module that registers an event handler at its top level registers it twice. Put `-- hot: skip` (never reloaded; a save only prints a restart notice) or `-- hot: fresh` (reloaded, but no state merge) in the **first 10 lines** of such a file.
* A module that returns a **function** instead of a table is replaced, and holders keep the old function.
* A function copied into another table or local (`local f = M.f`) **keeps the old code**.
* **LÖVE objects** created at a module's top level (images, fonts, worlds) are created again on reload.
* A function that is **already running** (a coroutine, or a callback stored in a table of the game) keeps its old code.
* `main.lua`'s top level runs again on save, so a **global** it assigns (`score = 0`) is reset; its locals are carried over.
* **`conf.lua`** is only read at startup: a save prints `restart to apply (Ctrl+F5)`.
* **Assets are not reloaded.** A changed file that is not a loaded module, or not a `.lua` file, only calls `hot.onChange(path)` if you set one; add its extension with `exts` to have it watched.

### Options

All optional, in code (`local hot = require("hotagent")`):

```lua
hot.setup{ interval = 0.25, overlay = true, catch = true, main = true, exts = {"lua", "glsl"}, log = print }
hot.onChange = function(path) end           -- a watched file changed that is not a loaded module
hot.onReload = function(name, path) end     -- after a module was reloaded
-- inside a module:  function M.on_hot_reload(self) end
hot.reload("player.lua")                    -- force one file now
hot.status()                                -- { active, files, paused, error, failure }
```

`overlay = false` hides the banners, `catch = false` lets errors crash the game as usual, and `main = false` stops `main.lua` from being reloaded (a save then asks for a restart). The tests are in `tests/test_hotagent.lua`.

## Sounds (Code and Map tools)

Five short sounds in `assets/` (plus `hintdismiss.ogg`) give the Code and Map tools some feedback. They are wired in `suite/sfx.lua`; the UI tool and `ultimate_ui/` keep their own sounds and never use these.

| File | Plays when |
|---|---|
| `typing_clicks.ogg` | a character is typed in the Code editor, or in a prompt opened from the Code / Map tool (Save As, Find, tile / entity dialogs, field inspector) |
| `backspacing_clicks.ogg` | Backspace removes something in the Code editor, or is pressed in one of those prompts |
| `syntax_error_save.ogg` | a file is saved in Code but has a syntax error (plays instead of `filesave.ogg`) |
| `filesave.ogg` | a file is saved in Code, a map is saved, or a map is exported to `levels/` |
| `delete_close_error.ogg` | a Code tab is closed, a Map entity or custom entity type is deleted, or either tool shows an error toast (including "unsaved changes" warnings and failed saves) |
| `hintdismiss.ogg` | **Got it** is pressed on the Map tool's Start here card |

Typing and backspace each use a single voice at normal pitch: every keystroke interrupts the previous click and restarts the sound from the beginning. A missing file or no audio device just means silence. **Code > Options > Sound FX > On / Off** (default On) mutes or restores all of the sounds above for the Code and Map tools (and the prompts they open). It is saved as `sound=on|off` in `monolith_code_options.txt`, shared with tool windows, and anything unreadable in the file becomes On. It only controls Monolith's own `assets/` sounds: the UI tool and `ultimate_ui/` keep their own sounds and are never affected. `sfx.volume` in `suite/sfx.lua` still sets the level.

## Typical workflow

1. **Code:** `Ctrl+Shift+N` to create a project, `Ctrl+N` then `Ctrl+Shift+S` to save `main.lua` (and `conf.lua`), `F5` to run it.
2. **Map:** `Alt+2`, build a map, `Ctrl+S` (to `<project>/maps`) and `Ctrl+G` (to `<project>/levels`).
3. **UI:** `Alt+3`, `F11` to edit, `Ctrl+Shift+E` to export. The files land in `<project>/ultimate_ui/ui/`.
4. **Build:** save everything, `Alt+4`, check the packed / left-out lists, `B`. Your game is in `build/<project>/<project>.love`.

## Saving, building and running safely (v0.0.8 audit)

What the v0.0.8 audit changed in behaviour you can see or rely on. Every item has a test in `tests/` (`test_write_safety.lua`, `test_module_contracts.lua`, `test_memory_bounds.lua`, `test_edge_case_guards.lua`, `test_build.lua`, `test_shell_popout.lua`). Saving, building and running have also been tested thoroughly in a real LÖVE window and are very stable.

| Area | Behaviour |
|---|---|
| **Saves are atomic** | Every write goes to `<file>.monolith-tmp`, is size-checked, then renamed over the original. If anything fails the original stays as it was, and a save onto a **folder** fails instead of replacing it |
| **Bad bodies are refused** | A save of non-text (nil / number / table) is refused with a message instead of throwing, including for CRLF files, exports and Map files |
| **Failed Save As** | The document keeps its old path and modified flag until the write has worked |
| **Run after a failed save** | `Run` saves all open files first and **refuses to launch** if any save failed, so you never run a stale copy of the game |
| **Build output folder** | Must be absolute and contain no `..`, and may not be inside Monolith's own folders except `build/` and `my_projects/`. Paths are normalised before that rule is checked (`//`, `/./`, trailing `/.` and backslashes are collapsed), so `/root//suite` cannot slip past. A sibling folder that merely shares a prefix (`/root/suite-backups`) is allowed. Checked when you choose it and again at build time |
| **Windows reserved names** | `con`, `nul`, `com1`...`com9`, `lpt1`...`lpt9`, `conin$`, `conout$`, the superscript `COM`/`LPT` variants, and names with spaces before the dot (`con .lua`) are refused in project names and project file paths. Ordinary names like `console.lua` and `com10.lua` still work. The name rules themselves are checked by tests and on paper rather than by creating every reserved name on a real Windows machine |
| **Run / Stop** | The game's pid is dropped once its exit line is read, so Stop cannot kill a recycled pid. Junk jobs and pids below 2 are refused |
| **Quit / switch / Build guard** | A tool that crashed while holding unsaved work is still counted as unsaved, so the quit guard, project switch and Build do not forget it |

**Memory bounds** (so long sessions stay flat):

| What | Cap |
|---|---|
| Undo history (per buffer) | 5000 steps **and** 16 MB of held text (`Buffer.UNDO_MAX_STEPS`, `Buffer.UNDO_MAX_BYTES`). When over a cap, the oldest **whole undo group** is dropped, never half of one, and never the newest group, so one `Ctrl+Z` always reverts a grouped edit completely |
| Console | 2000 lines |
| Game output read per poll | 64 KB, cut at a line boundary (`Runner.MAX_READ_BYTES`); a game that spams output is read over several polls |
| Autocomplete scan cache | last 8 texts **and** 2 MB of text in total (`Complete.SCAN_CACHE_MAX_BYTES`); one text larger than that is not cached |

## Tests and measuring

Plain Lua, no LÖVE needed: every test runs against a mock `love` and a real temp folder. From the Monolith folder (Linux / macOS; the tests use `/tmp` and `ls`):

```text
./tests/run_all.sh            # every test: one PASS / FAIL line each, a summary, exit code 1 if anything failed
./tests/run_all.sh memory     # only tests whose file name contains "memory" (several words allowed)
./tests/run_all.sh -v         # also print every test's full output
LUA=texlua ./tests/run_all.sh # pick the interpreter (default: luajit, then texlua, then lua)
```

`tests/run_all.sh` counts a test as failed on a non-zero exit, on any line starting with `FAIL`, or on `N FAILED` (a few older tests only print their result). A single test also runs on its own: `luajit tests/test_<n>.lua`.

The suite passes under **LuaJIT 2.1** (what LÖVE runs) and under Lua 5.3 (`texlua`) with identical counts. Stock `luajit` has no `utf8` library (LÖVE provides one), so the tests that need it load `tests/utf8_shim.lua`, a pure-Lua stand-in that only applies when no real `utf8` exists. `tests/test_popout.lua` and `tests/test_shell_popout.lua` use real local sockets, so they need the `socket` (LuaSocket) library for the interpreter you run them with: `sudo apt install lua-socket` on Debian / Ubuntu (LuaJIT finds it with no extra setup), or `luarocks --lua-version 5.1 install luasocket --local` elsewhere. `test_demo_project.lua` prints a few "startup check could not run" warnings because the mock `love` lacks `filesystem.remove`, `getVersion` and `isFused`; those are expected, not failures, as are the trapped-fault tracebacks that `test_shell_popout` prints on purpose.

Last full run (26 test files, **0 failed**, LuaJIT 2.1 and Lua 5.3):

| Suite | Result |
|---|---|
| `test_code`, `test_code_explorer`, `test_explorer`, `test_map2d`, `test_build` | all pass (284, 5, 46, 181, 136) |
| `test_demo_project` | all pass (94) |
| `test_framerate` | all pass (161) |
| `test_code_framerate_menu` | all pass (57) |
| `test_code_options` | all pass (101); includes Options > Sound FX |
| `test_shell_popout` | all pass (35); shell-side pop-out gating, no process is started |
| `test_popout` | all pass (132); uses real local sockets, so it needs LuaSocket |
| `test_sfx` | all pass (17) |
| `test_hotagent` | all pass (79); hot reload: module merge with state kept, main.lua reload, error handling, directives, file watching |
| `test_audit_fixes` | all pass (151); map file guards, launcher, module names |
| `test_resizefreeze` | all pass (21) |
| `test_write_safety` | all pass (69); atomic writes, path/folder guards, Save As state, build output folder, run-stop pid, workspace |
| `test_module_contracts` | all pass (46); contracts of `suite/runner.lua` and `suite/tools/code/options.lua`, glue/code facades still delegate |
| `test_memory_bounds` | all pass (36); trimmed code behaves exactly like the old code, undo-text cap, open/close and project-switch memory flat, per-frame allocation ceilings; under LuaJIT the real Code tool allocates about 2.6 KB per idle frame and 8.5 KB per typed letter (ceilings 10 / 60) |
| `test_edge_case_guards` | all pass (132); the checks failed before their fixes |
| `test_suite` | all pass (137); ported to the current project model |
| `test_ui_tool` | all pass (24) |
| `test_ui_tutorial` | all pass (41) |
| `test_ui_editor`, `test_ui_pages`, `test_ui_shape`, `test_ui_selection_visibility` | all pass |

### Memory profile

`tools/profile_gc.lua` is a measuring tool, not a test: `lua tools/profile_gc.lua [frames] [where] [nowave]` runs each tool's real update and draw loop against a mock `love` and reports KB allocated per frame and live memory before / after a long run (`where` adds the top allocation sites; `nowave` turns the wave background off). The collector is stopped while counting so every byte shows.

Profile, 300 frames per measurement (KB allocated per frame | live KB after a full collect, before → after):

| Case | KB / frame | Live KB |
|---|---|---|
| idle Code | 4.72 | 1961.9 → 1961.9 |
| idle Map | 30.89 | 2045.2 → 2045.1 |
| idle UI | 8.95 | 2610.5 → 2610.5 |
| idle Build | 7.21 | 2636.2 → 2636.2 |
| Code: cursor moving / key + frame / typing a letter | 4.72 / 5.17 / 10.90 | flat |
| wave ON (medium): idle Code / typing a letter | 5.06 / 14.80 | +0.1 |
| wave OFF, same file: idle Code | 5.33 | +0.1 |
| pop-out open + cancel, 300 cycles × 7 frames | 4.91 | 3065.2 → 3129.6 (+64.3) |
| pop-out, 900 cycles | n/a | +0.3 more: the +64 KB is one-time warm-up, not a leak |
| game running, 3000 console lines | 60.0 | +551.7 (the console's own 2000-line buffer filling; bounded) |
| game spamming 20000 lines (~1 MB) | 362 | +14.0 (`Runner.readLog` hands back 64 KB per poll; console already at its cap) |
| game crash with traceback, 21 runs in a row | 9.6 afterwards | 3132.6 (back to where it was; the console is cleared on Run) |
| tool throwing in `draw()` every frame (trapped) | 1.38 | +0.0, fault cleared when leaving the tool |
| soak, 3000 frames, all four tools, a letter every 5th frame, wave on | 14.7 | 3132.5 → 3234.7 (+102.2) |
| soak, 9000 frames | n/a | +338 with typing, +0.1 with typing off: growth is the typed text and its undo history, not a leak |

**Reading it:** nothing climbs. The only per-frame figure worth a look is the game-spam case (362 KB/frame), and it only exists while a game prints about 1 MB in roughly 24 s, capped per poll by design. Map idle (about 31 KB/frame) is the largest steady churn.

**What the mock cannot show:** GPU cost (the shader and canvas of the wave background), LÖVE's own allocations, and real frame-time hitches. **No `collectgarbage` pause / step setting has been changed**, and none will be unless a real LÖVE session shows hitches (watch `collectgarbage("count")` and `dt`). In real testing so far Monolith has run smoothly, with no hitches that called for it.

## Development log (v0.0.9)

### AI Assistant (local Ollama reviewer, `Alt+5`)
* **Function Chunker (`ai/chunker.lua`):** Pure-Lua scanner that indexes function boundaries (`function`, `local`, `assigned`, `field`, `anon`), maps compile/runtime errors via `Chunker.repair_range`, and splices patches back while preserving CRLF and trailing newlines.
* **Stateless Local Ollama Hook (`ai/json.lua`, `ai/ollama.lua`, `suite/tools/ai_thread.lua`):** Connects to your local HTTP Ollama instance (default `http://127.0.0.1:11434`, model `none` until pinged with `T` or set with `M`/`Shift+M`) in a non-blocking `love.thread`. Sends one function—or a checkbox multi-selection—at a time and clears context immediately after each response (`Context: 0 (cleared)`).
* **Safe Patching (`Apply Patch (A)`):** Extracts ` ```lua ` blocks, splices via `Chunker.splice`, and validates syntax (`loadstring`/`load`) before writing—allowing one-by-one repairs even when another function in the same file has an unrelated syntax error.
* **Workflow & Styling (`suite/tools/ai.lua`, `suite/tools/code/options.lua`):** Implements `snapshot()`/`restore()` for `Alt+W` pop-out windows and `Alt+1` <-> `Alt+5` tab switches, shares `WaveBG` + `code/lexer.lua` syntax highlighting + line-number gutter, and adds `Options > AI Assistant Themes` and `Options > AI Line Function Limiter` (`60, 120, 160, 180, 250, 400, 600, 800, 2000`) to `1 Code`.

### Code Editor EmmyLua & LÖVE2D Tools (`1 Code`)
* **Pure-Lua EmmyLua + LÖVE 11.x Index (`code/emmylua.lua`, `code/love_api.lua`, `code/complete.lua`):** Parses `---@class`, `---@field`, `---@param`, `---@return`, `---@type`, and doc comments, and infers LÖVE object types (`love.Image`, `love.Canvas`, `love.Font`, `love.Shader`, `love.Source`, `love.World`, `love.Body`, etc.) from constructors.
* **Editor Integration (`suite/tools/code.lua`):** Typed autocomplete entries (`fld`/`fn`/`api` + signature details), live call-signature hints near the cursor, and **`F12`** (`Edit > Go to Definition`) across project files.

### Tool Installer, Auto-UI Suite Template & Lua Hook Wirer (`6 Tool Installer`, `Alt+6`)
* **Catalog & Tagging (`suite/tools/tool_installer.lua`):** Fetches `666mayn` repositories (tagged `[tested]`) and `awesome-love2d` listings (tagged `[experimental]` until verified), caches them locally (`suite/registry_cache.lua`), and provides search, filter tabs (`All`, `666mayn`, `awesome-love2d`, `Tested`, `Experimental`, `Installed`, `Manual`), clickable `[experimental]` ↔ `[tested]` tag toggles (`suite/tool_tags.lua`), non-clickable `[INSTALLED]` guards against double-installation, and an `Open Updater` quick link on `Monolith`.
* **Auto-UI Suite Builder (`suite/tool_suite_template.lua`):** `Template.build` and `Template.scaffold` automatically wrap minimal Lua modules or functions into full Shell-contract-compliant Monolith suites with scissor clipping, `pcall` draw isolation, `status()`, and reserved-ID protection.
* **Lua Hook Wirer & Smart Library Extraction (`suite/tool_grabber.lua`):** Syntax-checks and smoke-loads tools before registering them in `suite/installed_tools.lua` (auto-loaded by `main.lua`), supports idempotent `Shell.register(...)` wiring (`wireMain`/`unwireMain`), scans `tools/` for manual integrations, and extracts only clean library folders/files (e.g. `g3d/` from `groverburger/g3d`) while discarding demo/test/asset bloat (with an interactive picker fallback when ambiguous).

### Monolith Updater (`MONOLITH > Updates`)
* **Folder Diff & Custom-Build Guard (`suite/tools/updater.lua`, `release.txt`):** Compares the running Monolith folder against `666mayn/Monolith` (`missing`, `outdated`, `modified`, `deleted_remote`), reads coupled `release.txt` patch notes and toasts the current release version, asks *"Are you on a custom Monolith build?"* before touching files, and supports per-file checkbox installation plus a prominent `INSTALL & RESTART` button backed by `suite/restarter.lua`.
* **Experimental Tinkerer Mode:** Opt-in `EARLY ACCESS UPDATER [DEV MODE - HIGHLY EXPERIMENTAL]` toggle pulls from the `shell` branch and replaces the release-version toast with an experimental-branch warning.

### Dev Mode & `tools/` Greenlisting (`suite/glue.lua`, `suite/explorer.lua`, `suite/tools/code/options.lua`)
* **`tools/` Default Access:** The `TOOLS` section in the Code Explorer is visible and writable by default for local utility scripts and manual tool integrations.
* **Dev Mode (`Options > Dev Mode`):** Persisted toggle (`monolith_code_options.txt`) that unlocks the `MONOLITH (DEV)` (`dev:` root) Explorer section so tinkerers can inspect and edit Monolith's own files safely.

### Build & Tests
* **Packer Exclusion (`suite/build.lua`) & Gitignore:** Added `ai_tests/` to `Build.DEV_PREFIXES` so AI test fixtures are never packed into `.love` builds, and gitignored `suite/tools/installed/`, `suite/installed_tools.lua`, `suite/tool_tags.lua`, and `suite/registry_cache.lua` so installed tools never conflict with the Updater.
* **New Test Suites:** `tests/test_ai_chunker.lua` (165 passed), `tests/test_ai_ollama.lua` (78 passed), `tests/test_emmylua.lua` (20 passed), `tests/test_dev_updater.lua` (65 passed), `tests/test_ui_tool.lua` (26 passed), and `tests/test_tool_installer.lua` (45 passed); all 32 test suites pass (`0` failures).

## Development log (v0.0.8)

v0.0.8 was built in five stages, in this order on purpose: **audit first, modularize second, measure garbage collection third, close what the first three missed, then verify it live on Windows and under LuaJIT.** The aim was to ship the audit, split and measure cleanly without losing shipping velocity: lock down invariants and boundaries first, split files along real seams rather than gutting working code, and measure memory behaviour before touching any GC setting. Throughout, the whole test suite was run before and after each change and compared against the baseline.

### Bug audit (lock down boundaries and data first)

*Method:* audit before refactoring so bugs are not moved around by a file split. Guard file writes and workspace boundaries; trace state transitions and nil edge cases; add `assert` sanity checks around critical invariants; reproduce and log each bug before a tiny targeted fix.

Fixed (each has a test in `tests/test_write_safety.lua`, `test_build.lua` or `test_shell_popout.lua`):

* Writes are atomic (`glue.lua` `atomicWrite`): temp file → size check → rename, original kept on any failure. A save onto a **folder** fails safely (found by test: the first draft of the Windows rename fallback would have moved a folder aside).
* Non-string bodies are refused with a message instead of throwing (`fs.write`, `writeFile`, `writeReal`, `Map.writeFile`).
* Save As no longer assigns `doc.path` before the write succeeds (`Workspace:save`); a failed Save As leaves path and modified flag alone.
* `Workspace:saveAll` returns `(saved, failed)`; Run refuses to launch a stale game when a save failed.
* Build output folder: absolute, no `..`, never inside Monolith's own folders except `build/` and `my_projects/` (`glue.checkOutputDir`); checked on choose **and** on build. `writeReal` refuses `..` and control characters.
* Windows device names (`con`, `nul`, `com1`...) refused in project file paths, not only project names.
* Run/Stop: the pid is dropped once the game's exit line is read, so Stop can never kill a recycled pid; pid < 2 and junk jobs refused.
* A crashed (faulted) tool that held unsaved work is still reported by the quit guard / project switch / Build (last known answer kept).
* `Map.writeFile` fallbacks check the write result and refuse `..` paths; `gotoLine` tolerates nil/NaN; the pop-out layout file load is `pcall`-guarded; `wavebg` survives a nil canvas; `filedropped(nil)` is safe.

### Modularization (carve seams without breaking momentum)

*Method:* once data and state flows are trustworthy, split the largest files selectively, only along natural boundaries that make future features and `suite/tools/` modules easier to build. Give each extracted module a small, predictable contract (inputs, returned state/events, explicit cleanup). One vertical slice at a time; the whole suite run before and after each slice with identical results.

Split out (first two slices):

* `suite/runner.lua` (from the "run a game" part of `suite/glue.lua`): a standalone launcher. `Runner.start(root, env)` / `stop(job, isWindows)` / `readLog(job)` / `loveExe()`. It knows nothing about projects; `glue.startGame` still validates the project (locate + `main.lua`) and then delegates, so `glue.startGame` / `stopGame` / `readLog` / `loveExe` keep their old names and behaviour.
* `suite/tools/code/options.lua` (from the options part of `suite/tools/code.lua`): `Options.new{ palette, shell = fn, relayout = fn }` → load / save / look + the Options menu row builders. It reads no editor state; the only global it touches is `love` (`love.filesystem` write / getInfo / read: three calls); the shell is looked up lazily so it can be built before `Code.load`. `code.lua` keeps the menu table and calls it.

New test: `tests/test_module_contracts.lua` (46 checks: both contracts, exit-line / pid handling, facade validation, damaged options file, `env.relayout`, early save).

Deliberately **not** split (too many shared locals to cut without risk; revisit when a feature needs them): `suite/shell.lua` (tools list / active tool / popout are shared by almost every function), the rest of `suite/tools/code.lua` (menus, panel, find, run glue), `glue.lua` fonts + hints (state is read directly as `glue.fontSize` / `glue.fontChoice` / `glue.hints` by other files), and `code/buffer.lua`. Candidates for the next slice: `glue` exports/ listing, `code.lua` menu bar drawing, the shell settings dropdown.

### Garbage collection (measured first, trimmed second)

*Method:* treat Lua's collector as an optimization step driven by data. Measure `collectgarbage("count")` and frame times during realistic actions, eliminate hot-loop allocation churn, check for lingering references, and tune collector parameters only with evidence.

Findings **before** any change:

* No leaks at idle: live memory after a full collect was flat in every tool over 900 frames. Opening/closing 300 files and 10 project switches stay flat too (`test_memory_bounds`). Console is capped (2000 lines), the autocomplete project index is keyed by path.
* Hot-loop churn (KB allocated per frame): Code idle 17.7 | Map idle 109.9 | Build idle 13.9 | typing a letter 272.
* One unbounded thing: the undo history was capped by **count** only (5000 steps). 150 whole-file edits of a 95 KB file held 28 MB, so 5000 would have been about 900 MB.

Changes (each kept behaviour identical; `test_memory_bounds` compares against the replaced code):

* `code/complete.lua`: `Complete.matches` no longer builds a table or strings per candidate per keystroke (it was the 270 KB per keystroke). Scanned file texts are cached (last 8, bounded); a single open file's cached tables are used directly instead of copied.
* `suite/glue.lua`: `textWidth` and `draw.text` take an ASCII fast path (no `gmatch` iterator / per-character strings); `draw.clip` reuses one scratch table.
* `map2d/editor.lua`: the per-block shade colour is one reused table instead of a new table per visible block per frame.
* `code/buffer.lua`: undo history also capped by **text held**: `Buffer.UNDO_MAX_BYTES = 16 MB`, oldest steps dropped, newest always kept; byte count kept in step by edit / undo / redo / `setText`.

**After** (same machine, same script): Code idle 4.0 | Map idle 30 | Build idle 6.5 | typing a letter 9.5 KB per frame. Live memory still flat.

Deliberately **not** done:

* No `collectgarbage()` pause/step changes (no memory climb and no frame-time stutter evidence).
* Map still allocates about 30 KB per frame (hit-test tables rebuilt each frame in `Editor:addHit` + the small `{hint, modal}` tables callers pass). Pooling them is the next step if the Map tool ever stutters.
* `Console:add` shifts up to 2000 entries per new line once full (CPU, not garbage); `table.move` would be faster but LuaJIT (LÖVE) has none.
* UI and Build tools: remaining churn is small (9 / 6.5 KB per frame), left alone.

Caveat: the per-frame ceilings in `test_memory_bounds` (Code idle < 10 KB, typing < 60 KB) are loose guards. They were sized under Lua 5.3 and re-checked under LuaJIT, where the real code stays well inside them (see the last entry of this log).

### Audit follow-up (close what the first three missed)

*Rule:* fix only what the earlier audit reproduced, one tiny change per bug, each with a test that fails before and passes after. No new features or new splits.

Fixed, each with a check in `tests/test_edge_case_guards.lua` (132 pass / 0 fail):

* `fs.write`: `type(text)` is checked first (project and `exports:` branches, CRLF files open). Before, the CRLF `gsub` ran before any type check, so nil / number / table bodies threw instead of being refused.
* `glue.checkOutputDir`: `//`, `/./`, trailing `/.` and backslashes are collapsed on the folder **and** the Monolith root before comparing; `..` still refused. A sibling folder that only shares a prefix stays allowed.
* Buffer: undo is trimmed by **whole group** (`Buffer:_trimUndo`; same rule for the 5000-step cap); the newest group is never dropped; `undoBytes` stays exact. Before, trimming dropped the oldest *entry* and could cut a group in half (measured: 241 chars → 121 left). Randomized check against an uncapped twin.
* Windows names: `CONIN$`, `CONOUT$`, superscript `COM`/`LPT`, `con .lua` refused (checked by tests and on paper).
* `Runner.readLog`: at most `Runner.MAX_READ_BYTES` (64 KB) per poll, cut at a line boundary; an exit line split by a chunk edge is still seen. `code.lua` now checks `job.exited`.
* `code/complete.lua` scan cache: also capped by `Complete.SCAN_CACHE_MAX_BYTES` (2 MB); a single larger text is not cached.
* `code/lexer.lua`: stray global `_` removed. `Map.writeFile` plain fallback is now temp file + size check + rename.
* Test paperwork refreshed so the suite reports real failures only: `test_code_options` (92/0), `test_ui_tutorial` (41/0; page-1 expectations follow the wording in `sandbox/tutorial.lua`), and `test_suite` (137/0; ported to the current project model with the project at `my_projects/game`, `fs.mtime` checked as `modtime:size`, Code starting on an untitled scratch tab). Modularization notes corrected (`options.lua` reads the `love` global 3 times; `test_shell_popout` 35/0 with LuaSocket).
* `tools/profile_gc.lua` extended with the wave background ON (stub shader), pop-out open/cancel cycles (launch faked), a running game with console output, 21 crashing runs, a tool that throws every frame, and a long soak. Two mock gaps were found and fixed on the way (`newQuad` had no `setViewport`, which made the wave draw fault: those first numbers were discarded). Numbers are in [Memory profile](#memory-profile).

**The audit follow-up is done.** The headless suite passes, and the audit work has since been tested thoroughly in a real LÖVE window, where v0.0.8 runs very stable.

### Live Windows testing, a Map crash fix and test-suite fixes

*Rule:* same as the audit follow-up: only what was reproduced, one small change per bug.

* **Live testing on Windows:** the running app was tested live on Windows in a real LÖVE window, alongside the existing Linux testing.
* **Map tool:** fixed a crash (a one-line fix).
* **Test suite under LuaJIT:** the suite had only been run on Lua 5.3. Running it under real LuaJIT (what LÖVE uses) turned up problems in the tests themselves, not in the app, so no app code changed:
  * `tests/test_edge_case_guards.lua`, `test_write_safety.lua`, `test_build.lua` and `test_ui_editor.lua` failed on `module 'utf8' not found`, because stock LuaJIT has no `utf8` library. New `tests/utf8_shim.lua` (pure Lua; used only when no real `utf8` exists) fixes it, and is also registered for the code under test.
  * `tests/test_memory_bounds.lua` reported Code idle at 61.8 KB per frame and typing at 61.4 KB per frame. About 50 KB of that was the test's own mock, whose `setScissor` built a new `{ ... }` table on every clip call. The mock now reuses one table, and the real code measures about 2.6 KB idle and 8.5 KB typing (ceilings 10 / 60).
  * The "open/close 300 files: live memory is flat" check failed (+580 to +814 KB), but there is no leak: LuaJIT keeps compiled traces on the GC heap, so memory climbs for about 30 cycles and then flattens (about +5 KB per 100 cycles). The warm-up now runs until the heap settles, and the check judges the quietest of up to 4 windows, since a real leak grows in every window and a late JIT compile only lands in one.
  * `tests/test_code_options.lua` used `table.unpack`, which stock LuaJIT lacks; it now uses `(unpack or table.unpack)`.
* **One command for the whole suite:** `tests/run_all.sh` (see [Tests and measuring](#tests-and-measuring)).
* **Result:** 26 test files, 0 failed, under LuaJIT 2.1 and Lua 5.3.

### Hot reload (new in v0.0.8, not part of the audit)

`libs/hotagent.lua` (one file, no dependencies) and `tests/test_hotagent.lua` (79 checks). Code's **Run > Hot Reload** toggle (default On) and the launcher change are small: the runner sets `MONOLITH_HOT=1` for the game it starts, and every new project gets a `main.lua` that requires the agent first (the agent itself stays in Monolith's `libs/`). How it works, and where it stops, is under [Hot reload](#hot-reload-running-games).

## Status and known gaps

**Known issue: resizing a window by its border is not smooth.** Dragging the edge of a window (a pop-out tool window, or the main window when it is not fullscreen) stutters and lags. It gets worse as the window gets bigger (noticeable past about 1200 px wide), and a fast drag only catches up when you let go; a slow, careful drag can inch along. It has been seen on Windows and on Linux (Wayland).

* **It is not Monolith's code.** A bare LÖVE window with a grid and a frame-time readout, none of Monolith's code, does exactly the same, and it is identical with VSync on or off. LÖVE 11.5's own per-resize work is small (it updates the viewport and projection matrix), so the cost is below Lua, in how SDL2 and the OS resize a GL window surface.
* **On Windows it cannot be fixed from inside LÖVE 11.** While a window border is held, LÖVE 11 runs no callbacks at all (no `love.update`, no `love.draw`), so nothing in Monolith gets a chance to run until the button is released. The known workaround (an SDL event watch through FFI that redraws from inside the drag) is reported to break on some platforms in LÖVE 11 and not to work in LÖVE 12, so Monolith does not use it.
* **What Monolith does to limit the damage** (`suite/resizefreeze.lua`, applied by the shell, so every tool gets it without knowing): while a window is being resized the tools are not updated or drawn, the last frame is shown stretched to the new size, and the tools get ONE `love.resize` with the final size when the drag ends. The shell also owns the clock tools read (`love.timer.getTime`): it stands still while frozen and a stalled frame is never shown as a time jump, so menus no longer replay their pop-in animations on every resize. The end of a drag is found from the real left-button state read through SDL (Windows, X11, macOS; no timer). On Wayland SDL cannot report the global button, so it falls back to "no resize event for 0.25 s". A window never stays frozen more than 2 s without a resize event. `FrameRate` and `suite/resizeprobe.lua` use real time (`love.timer.getRealTime`), not the shell clock. Covered by `tests/test_resizefreeze.lua`.
* **Not tried:** LÖVE 12. One forum post says its main loop keeps running during a resize; that is unverified here. Monolith targets LÖVE 11.5 (`conf.lua`). If a stable LÖVE 12 smooths this out, moving to it is the fix.
* **If you want to measure it yourself:** `MONOLITH_PROFILE=1 love .` after adding `require("suite.resizeprobe").install()` to the end of `main.lua` writes `resize_profile.txt` to the save folder, splitting each frame into update, draw and present time.

**Small corners not yet confirmed (v0.0.8 itself is very stable in testing):**

* Hardware-dependent behaviour on other machines: wave background GPU cost on weak GPUs. (Live testing of the running app on Windows has been done; see the [Development log](#development-log-v008).)
* The wave background's real GPU cost.

**Platforms:**

* **Linux and Windows:** features are tested for v0.0.8.
* **macOS:** not officially supported until beyond v0.1.0, and possibly around v0.1.3. It is untested (`Cmd` is treated as `Ctrl`), so expect rough edges if you try it.
* The Windows reserved-name rules are checked by tests and on paper. Run output can arrive buffered on some platforms.
* Frame limits above 60 fps are covered by tests against a mock clock; behaviour on your own high-refresh monitor may vary.
* Shell-outs remain for folder creation (`os.execute`) and for the Run launcher / Stop (`taskkill`, `kill`), which can flash a console on Windows.

**Testing and performance:**

* The memory profile numbers come from Lua 5.3 and a mock `love`, not a real window. The test suite itself also passes under LuaJIT 2.1, where per-frame sizes differ a little but the churn is in the same places. Real-window testing of v0.0.8, including live testing on Windows, has shown it running well.
* The Map tool still allocates about 31 KB per frame while idle (its hit-test tables are rebuilt each frame), the largest steady churn measured. A game that spams roughly 1 MB of output costs about 360 KB per frame while it does. Neither has shown a problem yet because there is no real frame-time data.
* `Console` shifts up to 2000 entries for every new line once it is full (CPU, not garbage).

**Features and design not done:**

* The UI tool previews Monolith's own `ultimate_ui/`, not the open project's menus.
* No project rename, delete, or new-folder; no split view; no project-settings view for `conf.lua`; no new-project template.
* Map: layers are still z-based; no tile-type delete, multi-select, or region copy/paste; custom entity types have no props.
* Tools do not talk to each other yet (no entity-to-script jump, no asset browser).
* Modularization covered only the game launcher (`suite/runner.lua`) and the Code options (`suite/tools/code/options.lua`). `suite/shell.lua`, the rest of `suite/tools/code.lua`, the font and hint code in `suite/glue.lua` and `code/buffer.lua` are deliberately still large single files.

## Project layout

```text
main.lua            registers tools, forwards love.* callbacks to suite/shell
conf.lua            window settings (tool windows: not fullscreen, no console)
suite/shell.lua     tool bar, status bar, toasts, prompt, settings menu, project switching, pop-out windows, fault isolation, quit guard (TOOL CONTRACT at top)
suite/popout.lua    pop-out bridge: host / tool-window sockets, snapshots, dirty flags, project sync, remote calls, window layout file
suite/framerate.lua VSync + Frame Limit pacer and Monolith's own love.run
suite/resizefreeze.lua  freeze on a snapshot while a window is resized; the shell clock (see Status and known gaps)
suite/resizeprobe.lua   optional resize profiler (MONOLITH_PROFILE=1), not installed by default
suite/wavebg.lua    Background Waves (Code tool): shader + half-resolution canvas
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
suite/tools/code/   pieces of the Code tool split out of code.lua: options.lua (themes, colors, fonts, VSync, waves, saved options)
code/               pure Lua Buffer, Lexer, Errors, View, Workspace, Console, Search, Complete
map2d/              2D map editor (editor.lua) + map core (map, history, entities, surfaces, routes, raycast)
libs/multidisplay/  multi-display library (dock, layout, sync, spawn); licence in licenses/LICENSE-multidisplay
libs/hotagent.lua   live hot reloader that runs inside the game being run (see Hot reload); it stays in Monolith and is never copied into a project
ultimate_ui/        UI template + sandbox (`FULLSCREEN` defaults ON and supports `other_settings.syncFullscreen`); exports/ holds backup copies
assets/             Monolith's own sound effects (see Sounds)
my_projects/        your projects (one folder each)
maps/  levels/      Monolith's own maps and exported levels (the no-project fallback)
exports/            sample UI-editor exports shipped with the repository
reference_screenshots/  the images used by this README
tests/              headless test files (mock LÖVE) + run_all.sh (runs them all) + utf8_shim.lua (utf8 stand-in for plain luajit); see Tests and measuring
tools/profile_gc.lua  measuring tool (not a test): KB allocated per frame per tool, live memory over a long run, top allocation sites, plus the wave-on, pop-out, running-game, crash and soak runs: `lua tools/profile_gc.lua 300 [where] [nowave]`
build/              default .love output (git-ignored)
```

New tools can be added by creating a tool module under `suite/tools/` and registering it with `Shell.register(...)` in `main.lua`.

## Planned updates

**v0.0.9 → v0.1.0 scope:** Following live **Linux** and **Windows 11** full-suite confirmation, **v0.0.9–v0.1.0 is feature-locked (no new features)**. Focus is strictly on hardening and polishing the current Monolith:

* **Stability & Reliability:** Keep the pipeline bug-free across Windows and Linux, including multi-window/pop-out edge cases and automated multi-process pop-out tests.
* **Garbage Collection & CPU Overhead:** Reduce per-frame allocations, improve GC behavior, and trim CPU overhead.
* **Codebase Modularization & Optimization:** Clean up and modularize existing subsystems where it improves maintainability and performance without adding new feature surface.

---

# Dev scope ideas (exploratory)

> **Read this as a sandbox, not a roadmap.** Everything below is me playing with ideas and setting personal development goals for Monolith. None of it is a promise, and none of it is set in stone as the direction the project will take. Version numbers are a way of ordering my own thinking and may be reshuffled, shrunk or dropped. The concrete, committed work is in [Planned updates](#planned-updates) above.

## Next up (before v0.0.8 ships)

* **Soundscape pass.** A bit of a redesign through some FL Studio sound work and compression, with the emphasis on *a bit*: the goal is not to annoy the user. That is also why the failsafe **Options > Sound FX > On / Off** for the Code editor and Map editor (and any tools wired to them) exists.
* **Crisp feel and tight timings** so it feels good on any computer. Lightweight GPU, CPU and RAM footprint has been great in testing so far, including live testing on Windows. v0.0.8's modularizations should also give LÖVE a better garbage-collection flow, and sfx response is already high in testing (`sfx.lua`).
* **Compression.** Run lower bitrates for all sounds, including the packaged Ultimate UI sounds, and compress the reference screenshots so they do not eat the repo's size ceiling. I do not expect to approach even 100 MB, or really even 50 MB, but it is nearing 20 MB with images and such, so compression should help.

Implementation feels really good so far and the tools' design is becoming very efficient to use.

## v0.1.0 aims

* **Soundscape upgrade:** a complete sfx soundscape for a more finished feel. Maybe a better sound pack for Ultimate UI, or soundscape *themes* for it that could be backported. Compress sounds afterwards so downloading the tool with all its assets takes a couple of seconds (that is the scope goal).
* **Optional tooling over a websocket** that connects to my repo, other willing tool-devs' repos, or compatible repos.
  * A repo compatibility update?
  * "Compatible with awesome-love / awesome LÖVE tools list" would be a fantastic goal.
  * [groverburger/g3d](https://github.com/groverburger/g3d) as an example.
* **Possibly integrate EmmyLua / LuaLS** by running an external language server over JSON-RPC as a sub-process bridge.
  * Would greatly improve the coding suite for full LÖVE2D + Lua focused code and feel closer to how VS Code works with LÖVE2D tooling.
  * This would basically be the base code for: auto-typed UI elements, map and entity autocomplete, and clean `.love` packing.
* **Line-by-line breakpoint debugging in the code editor:** breakpoints, watch variables, a live REPL, and profilers.
* **Dock hiding in the code editor:** collapsing sidebars/docks gives breathing room when you just want to focus on code or inspect a wide line, then brings panels back when you need the file tree or console.
* **Checkboxes next to registered tools:** instead of hard-coding every module as always visible or always loaded, toggle registered tools on/off to keep the top bar and shell clean, and enable specialized tools (UI, map, AI/test helpers) only when wanted.

## v0.1.1 aims

* **Feedback link:** a hyperlink that opens the default browser to a feedback DM window on Reddit, X or similar.
* **Built-in updater:** once the workspace has quick UI toggles and modular tools, an updater turns alpha iteration from manual zip/git swapping into a one-click or command check. Especially useful while shipping fast QoL updates like VSync, FPS limiters and UI/map polish as a solo dev.
* **Random dev note:** some helpers favor pragmatic Lua idioms over heavy abstractions, and a few edge cases are worth watching as multi-window use gets stressed: rapid concurrent updates to the same key in `sync.lua`, and fallback RNG seeding when `/dev/urandom` is not used.

## v0.1.3 aim (roughly)

* **Official macOS support.** Not before v0.1.0, and v0.1.3-ish is my loose target rather than a promise. Until then Linux and Windows are the tested platforms. This would mean real testing of `Cmd` handling, the Run launcher and pop-out window launching on a Mac.

## v0.1.5 aim

* **Self-contained `.monolith` cartridges.**

## v0.2.0 aim

* **Built-in Ollama support** for hooking local AI into Monolith. --DONE!!! ITS SO COOL!! IM LOSING IT OVER HERE I DONT USUALLY LOSE IT!

## v0.3.0 and beyond

* **Module installer / app-store idea:** connect a Monolith module installer build directly to both my repositories (for experimental alpha builds) and the community-curated [love2d-community/awesome-love2d](https://github.com/love2d-community/awesome-love2d) list, which would turn Monolith into an instant, searchable app store for the entire LÖVE ecosystem. This could be massively interesting to a lot of devs on the LÖVE forums, I think.
