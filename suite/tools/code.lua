-- suite/tools/code.lua
-- The code editor tool: code.Workspace (tabs, save, lint, error jumping) wired to LÖVE through
-- suite/glue.lua, plus the things a window needs that the pure-Lua core does not have:
-- a doc tab strip, quick-open, find / replace, project search, run + console, autocomplete, zoom.
--
--   Ctrl+O  open: pick a project, then one of its files     Ctrl+P  quick-open in the open project
--   Ctrl+N new file   Ctrl+Shift+N new project   Ctrl+W close (twice to discard)
--   Ctrl+S save       Ctrl+Shift+S save as: pick a project, then a file name
--   Only files inside your projects can be opened or saved (see suite/glue.lua).
--   Ctrl+F find (Enter next, Shift+Enter previous)   F3 / Shift+F3   Ctrl+G go to line
--   Ctrl+H replace in this file   (type what to find, Enter; then the replacement:
--                                  Enter = replace ALL, Shift+Enter = replace the next one)
--   Ctrl+Shift+F  find in all project files -> results in the Search panel (click a line to jump)
--   F5 run the project (saves open files first)   Ctrl+F5 restart   Shift+F5 stop
--   Ctrl+`  show / hide the bottom panel          F8 / Shift+F8  next / previous error or result
--   Ctrl+E  jump to the file:line of an error message on the clipboard
--   Ctrl+Space autocomplete (also pops up by itself after 2 letters, or after "." / ":")
--             Up/Down choose, Tab accepts (Enter accepts once you have used Up/Down), Esc closes
--   Ctrl+B  show / hide the Explorer (left sidebar: your project's files + the UI editor's exports/)
--   Ctrl+PgUp/PgDn  switch file      Ctrl+= / Ctrl+- / Ctrl+0  zoom
--   Menus (top-left, or Alt+F / Alt+E / Alt+V / Alt+R / Alt+O): File, Edit, View, Run, Options
--   Options: Code Color, Suite Themes, Suite Font, Map Editor Font, Map Editor Themes, Hints, VSync, Frame Limit, Background Waves (see "options" below)
--   plus everything in code/view.lua's keymap (undo, comment, duplicate line, ...)
--
-- Sounds (assets/*.ogg via suite/sfx.lua): typing, backspace, save, and tab close / error toasts.
--
-- Run starts `love <project>` as its own process (see glue.startGame); the Console tab tails its output.
-- A line like "main.lua:12: attempt to ..." is clickable. Case rule for find / replace / search:
-- smart-case (all lower-case = ignore case; any capital = match case).

local glue = require("suite.glue")
local code = require("code")
local Console = code.Console
local Search = code.Search
local Complete = code.Complete
local Explorer = require("suite.explorer")
local sfx = require("suite.sfx")              -- satisfaction sounds (typing, backspace, save, close/delete/error)
local WaveBG = require("suite.wavebg")        -- soft moving wave pattern behind the editor text (GPU, see wavebg.lua)

local Code = { id = "code", title = "Code" }

local ws, shell
local rect = { 0, 0, 800, 600 }
local tabRects = {}
local hoverX, hoverY = -1, -1   -- last mouse position seen by the tool (for the tab close "x")
local TAB_X_W = 16             -- room reserved at the right of every tab for its close "x"
local lastFind, lastSearch = "", ""
local armedClose, armedT = nil, 0
local pollT = 0
local exploreT = 0
local savedRepeat
local SCRATCH = "-- Monolith\n"       -- what the untitled file holds at startup

local C = {
  tab = { 0.12, 0.13, 0.17, 1 }, tabActive = { 0.095, 0.105, 0.135, 1 },
  text = { 0.88, 0.90, 0.95, 1 }, dim = { 0.50, 0.54, 0.62, 1 },
  error = { 0.95, 0.40, 0.40, 1 }, line = { 0.19, 0.30, 0.52, 1 },
  bg = { 0.095, 0.105, 0.135, 1 },
  bar = { 0.105, 0.115, 0.145, 1 }, menu = { 0.13, 0.145, 0.19, 1 }, menuSel = { 0.22, 0.34, 0.60, 1 },
  ok = { 0.45, 0.85, 0.55, 1 }, info = { 0.55, 0.72, 1.0, 1 }, panel = { 0.085, 0.092, 0.12, 1 },
}

local function tabH() return glue.host.lineHeight + 6 end
local function topH() return tabH() * 2 end      -- menu bar row + doc tab row

-------------------------------------------------------------- bottom panel --
-- Two tabs share one panel: "console" (the running game's output + Monolith's own run messages)
-- and "search" (project search results). Each is a code.Console, so lines can carry file:line.

local panel = { open = false, tab = "console", rows = 10, sel = { console = nil, search = nil },
                scroll = { console = 0, search = 0 }, follow = { console = true, search = true } }
local runC = Console.new()
local searchC = Console.new()
local panelRects = {}      -- { tabs = { console = r, search = r }, buttons = { {id=, r=}... }, body = r }

local function panelConsole() return panel.tab == "search" and searchC or runC end

-- height the panel takes from the tool's area (0 when closed); never starves the editor
local function panelH()
  if not panel.open then return 0 end
  local lh = glue.host.lineHeight
  local avail = rect[4] - topH() - lh * 5 - tabH()
  local rows = math.max(2, math.min(panel.rows, math.floor(avail / lh)))
  return tabH() + rows * lh + 4, rows
end

local explorer          -- the left sidebar (suite/explorer.lua), created in Code.load

-- width the sidebar takes from the left of the tool's area (0 when hidden)
local function sideW()
  return (explorer and explorer.open) and explorer:widthFor(rect[3]) or 0
end

local function expectedRect()
  local sw = sideW()
  return rect[1] + sw, rect[2] + topH(), math.max(0, rect[3] - sw), math.max(0, rect[4] - topH() - panelH())
end

local function relayout()
  if not ws then return end
  ws:setRect(expectedRect())
end

local function doc() return ws and ws.active end

---------------------------------------------------------------- operations --

-- every open goes through here: only files of the open project can be read
local function openPath(path)
  local d, err = ws:open(glue.relPath(path) or path)
  if not d then shell.toast("Cannot open: " .. tostring(err), 4, "error"); return nil end
  relayout()
  return d
end

-- File > Open: pick a project, then one of its files. The project switches once a file is chosen.
local function openFromProject()
  shell.pickProject("Open - project", function(name)
    local ok, why = shell.canOpenProject(name)
    if not ok then shell.toast(why, 5, "error"); return end
    local files = glue.listFiles(name)
    if #files == 0 then
      if shell.openProject(name, true) then shell.toast(name .. " has no files yet - Save As puts one there", 4) end
      return
    end
    shell.prompt{
      label = "Open from " .. name, items = files,
      onSubmit = function(_, item)
        if not item then shell.toast("Pick one of the listed files", 3, "error"); return "keep" end
        if shell.openProject(name, false) then openPath(item) end
      end,
    }
  end)
end

-- Ctrl+P: the files of the open project
local function quickOpen()
  if not glue.hasProject() then openFromProject(); return end
  local files = glue.listFiles()
  if #files == 0 then openFromProject(); return end
  shell.prompt{
    label = "Open from " .. glue.projectName(), items = files,
    onSubmit = function(_, item)
      if not item then shell.toast("Pick one of the listed files", 3, "error"); return "keep" end
      openPath(item)
    end,
  }
end

---------------------------------------------------------------- autocomplete --

local index = Complete.newIndex()
local indexQueue, indexPending = nil, true
local ac = nil          -- { line, startCol, ctx, items, sel, live, touched } while the popup is open

local function indexPendingAgain() indexPending = true end

local function reindex(d)
  if d and d.path and d.path:match("%.lua$") then index:set(d.path, d.buffer:getText()) end
end

local function closeAC() ac = nil end

local function liveTexts()
  local out = {}
  for _, dd in ipairs(ws.docs) do out[#out + 1] = dd.buffer:getText() end
  return out
end

-- is the cursor in code (not inside a string or a comment)?
local function inCode(d)
  local b = d.buffer
  for _, t in ipairs(d.view.cache:get(b.lines, b.cl)) do
    if t[1] <= b.cc and b.cc <= t[2] and (t[3] == "comment" or t[3] == "string") then return false end
  end
  return true
end

-- recompute the popup for the cursor position. force: Ctrl+Space (works with an empty prefix after a dot)
local function updateAC(force, typed)
  local d = doc()
  if not d then closeAC(); return end
  local b = d.buffer
  if b:selection() then closeAC(); return end
  local ctx, prefix, startCol = Complete.contextAt(b.lines[b.cl], b.cc)
  local want = force or #prefix >= 2 or (ctx and (prefix ~= "" or typed == "." or typed == ":"))
  if not want or not inCode(d) then closeAC(); return end
  local live = (ac and ac.line == b.cl and ac.live) or liveTexts()
  local items = Complete.candidates(prefix, ctx, { index = index, live = live, limit = 40 })
  if #items == 0 then closeAC(); return end
  local sel = 1
  if ac and ac.line == b.cl and ac.startCol == startCol then
    for i, it in ipairs(items) do if it.text == ac.items[ac.sel].text then sel = i; break end end
  end
  ac = { line = b.cl, startCol = startCol, ctx = ctx, items = items, sel = sel, live = live,
         touched = (ac and ac.touched) or force or false }
end

local function acceptAC()
  local d = doc()
  if not (ac and d) then return end
  local item = ac.items[ac.sel]
  local b = d.buffer
  if item and b.cl == ac.line then
    -- replace the whole word under the cursor: from where it starts to where it ends (past the cursor too)
    local endCol = b.cc + #(b.lines[b.cl]:sub(b.cc + 1):match("^[%w_]*") or "")
    b:setCursor(ac.line, ac.startCol)
    b:setCursor(ac.line, endCol, true)
    b:insert(item.text)
    d.view:resetBlink(); d.view:ensureCursorVisible()
  end
  closeAC()
end

-- a few files per frame, so opening a big project never stalls
local function stepIndex()
  if indexPending then
    indexPending = false
    indexQueue = {}
    for _, p in ipairs(glue.listFiles()) do if p:match("%.lua$") then indexQueue[#indexQueue + 1] = p end end
  end
  if not indexQueue then return end
  for _ = 1, 4 do
    local p = table.remove(indexQueue)
    if not p then indexQueue = nil; return end
    local text = glue.fs.read(p)
    if text then index:set(p, text) end
  end
end

----------------------------------------------------------- save / find / replace --

-- write document d as `rel` inside `project`, opening that project
local function saveInto(d, project, rel)
  local ok, why = shell.canOpenProject(project, d)
  if not ok then shell.toast(why, 5, "error"); return end
  local other
  if project == glue.projectName() then
    other = ws:find(rel)
    if other == d then other = nil end
    if other and other.buffer:isModified() then
      shell.toast(rel .. " is open with unsaved changes - save or close it first", 5, "error"); return
    end
  end
  -- write first: if it fails, nothing about the open document or project has changed
  local wrote, err = glue.writeFile(project, rel, d.buffer:getText())
  if not wrote then shell.toast("Save failed: " .. tostring(err), 5, "error"); return end
  if not shell.openProject(project, true, d) then return end
  if other then ws:close(other, true) end
  ws.active = d
  wrote, err = ws:save(d, rel)
  if not wrote then shell.toast("Save failed: " .. tostring(err), 5, "error"); return end
  indexPendingAgain()
  relayout()
  sfx.play(d.error and "syntax" or "save")
  shell.toast("Saved " .. project .. "/" .. rel, 2.5, "ok")
end

local function askFileName(d, project)
  if not d then return end
  local start = d.path or (not glue.exists("main.lua", project) and "main.lua") or "untitled.lua"
  shell.prompt{
    label = "Save in " .. project, text = start, selectAll = true,
    onSubmit = function(text)
      local rel, err = glue.fileName(text)
      if not rel then shell.toast(err, 4, "error"); return "keep" end
      local same = project == glue.projectName() and rel == d.path
      if not same and glue.exists(rel, project) then
        shell.prompt{
          label = "Replace " .. rel .. "? Enter=yes Esc=no",
          onSubmit = function() saveInto(d, project, rel) end,
        }
        return
      end
      saveInto(d, project, rel)
    end,
  }
end

-- File > Save As: pick a project (listed below the prompt), then name the file
local function saveAs()
  local d = doc()
  if not d then return end
  if #glue.listProjects() == 0 then
    shell.newProjectPrompt(function(name) askFileName(d, name) end, d)
    return
  end
  shell.pickProject("Save In Project", function(name) askFileName(d, name) end)
end

local function newFile() ws:newFile(); relayout() end
local function newProject() shell.newProjectPrompt() end

local function showProjectsFolder()
  local dir = glue.projectsDir()
  if not glue.makeProjectsFolder() then shell.toast("Could not create " .. tostring(dir), 5, "error"); return end
  if love.system.openURL then love.system.openURL("file://" .. dir) end
  shell.toast("Projects folder: " .. dir, 6)
end

local function doFind(backwards)
  local d = doc()
  if not d then return end
  if lastFind == "" then return end
  local l, c1, c2 = d.buffer:find(lastFind, { backwards = backwards, matchCase = Search.smartCase(lastFind) })
  if not l then shell.toast("Not found: " .. lastFind, 2, "error"); return end
  d.buffer:selectMatch(l, c1, c2)
  d.view:ensureCursorVisible()
  d.view:resetBlink()
end

local function selectionOrLast(last)
  local d = doc()
  local sel = d and d.buffer:selectedText()
  if sel and sel ~= "" and not sel:find("\n") then return sel end
  return last
end

local function openFind()
  local d = doc()
  if not d then return end
  lastFind = selectionOrLast(lastFind)
  shell.prompt{
    label = "Find", text = lastFind, keepOpen = true, selectAll = true,
    onChange = function(text)
      lastFind = text
      local sl, sc = d.buffer:selection()
      if sl then d.buffer:setCursor(sl, sc) end    -- search from the start of the current match
      doFind(false)
    end,
    onSubmit = function(_, _, mods) doFind(mods and mods.shift) end,
  }
end

-- replace the selection when it IS the match, then select the next one
local function replaceNext(find, repl)
  local d = doc()
  if not d then return end
  local b = d.buffer
  local mc = Search.smartCase(find)
  local sel = b:selectedText()
  if sel ~= "" and ((mc and sel == find) or (not mc and sel:lower() == find:lower())) then b:insert(repl) end
  local l, c1, c2 = b:find(find, { matchCase = mc })
  if l then
    b:selectMatch(l, c1, c2)
    d.view:ensureCursorVisible(); d.view:resetBlink()
  else
    shell.toast("No more matches for " .. find, 2)
  end
end

local function replaceAll(find, repl)
  local d = doc()
  if not d then return 0 end
  local n = d.buffer:replaceAll(find, repl, { matchCase = Search.smartCase(find) })
  d.view:ensureCursorVisible()
  shell.toast(n == 0 and ("Not found: " .. find) or ("Replaced " .. n .. " in " .. ws:name(d) .. "  (Ctrl+Z undoes)"), 3, n == 0 and "error" or "ok")
  return n
end

local function openReplace()
  local d = doc()
  if not d then return end
  shell.prompt{
    label = "Replace - find", text = selectionOrLast(lastFind), selectAll = true,
    onSubmit = function(find)
      if find == "" then return end
      lastFind = find
      local d2 = doc()
      if d2 and #d2.buffer:findAll(find, { matchCase = Search.smartCase(find) }) == 0 then
        shell.toast("Not found: " .. find, 2, "error"); return
      end
      shell.prompt{
        label = "Replace '" .. find .. "' with (Enter: all, Shift+Enter: next)", text = "",
        onSubmit = function(repl, _, mods)
          if mods and mods.shift then replaceNext(find, repl); return "keep" end
          replaceAll(find, repl)
        end,
      }
    end,
  }
end

local function gotoLine()
  local d = doc()
  if not d then return end
  shell.prompt{
    label = "Go to line (1-" .. d.buffer:lineCount() .. ")",
    onSubmit = function(text)
      local n = tonumber(text:match("^%s*(%d+)"))
      if n then d.view:gotoLine(n) end
    end,
  }
end

local function closeDoc(d, again)
  if not d then return end
  local ok = ws:close(d, armedClose == d)
  if ok then armedClose = nil; sfx.play("delete"); return end
  armedClose, armedT = d, 3
  shell.toast("Unsaved changes in " .. ws:name(d) .. " - " .. (again or "Ctrl+W again to discard"), 3, "error")
end

local function closeActive() closeDoc(doc()) end

local function cycle(dir)
  if #ws.docs < 2 then return end
  local idx = 1
  for i, d in ipairs(ws.docs) do if d == ws.active then idx = i end end
  ws.active = ws.docs[(idx - 1 + dir) % #ws.docs + 1]
end

local function jumpToClipboardError()
  local text = love.system.getClipboardText() or ""
  local d, e = ws:showError(text, function(file) return glue.relPath(file) or file end)
  if d then
    relayout()
    shell.toast(("%s:%d  %s"):format(e.file, e.line, e.message), 4)
  else
    shell.toast("No file:line found on the clipboard", 3, "error")
  end
end

local function zoom(delta)
  glue.setFontSize(delta == 0 and glue.DEFAULT_SIZE or glue.fontSize + delta)
  relayout()
end

-- Save for the menu: Save As when the file has no path yet
local function saveActive()
  local d = doc()
  if not d then return end
  if not d.path then saveAs(); return end
  local ok, err = ws:save(d)
  if not ok then shell.toast("Save failed: " .. tostring(err), 5, "error")
  elseif d.error then sfx.play("syntax"); reindex(d); shell.toast(("Saved - syntax error line %d: %s"):format(d.error.line, d.error.message), 5, "error", true)
  else sfx.play("save"); reindex(d); shell.toast("Saved " .. ws:name(d), 1.5, "ok") end
end

--------------------------------------------------------- jump / search results --

-- open file:line (selecting the matched text for search hits, marking the line for errors)
local function jumpTo(file, line, col, len, msg)
  local d = openPath(file)
  if not d then return false end
  d.view:gotoLine(line)
  if col and len then d.buffer:selectMatch(math.min(line, d.buffer:lineCount()), col, col + len)
  elseif msg then d.view:setMarkers({ { line = line, kind = "error", message = msg } }) end
  d.view:resetBlink()
  return true
end

local function jumpToEntry(c, i)
  local e = c.lines[i]
  if not (e and e.file) then return end
  jumpTo(e.file, e.line, e.col, e.len, e.kind == "error" and e.text or nil)
end

local function stepJump(dir)
  local c = panelConsole()
  local from = panel.sel[panel.tab]
  local i = c:nextJump(from, dir)
  if not i then shell.toast(panel.tab == "search" and "No search results" or "Nothing to jump to in the console", 2); return end
  panel.open = true
  panel.sel[panel.tab] = i
  panel.follow[panel.tab] = false
  local _, rows = panelH()
  rows = rows or panel.rows
  local sc = panel.scroll[panel.tab]
  if i <= sc then panel.scroll[panel.tab] = i - 1 elseif i > sc + rows then panel.scroll[panel.tab] = i - rows end
  relayout()
  jumpToEntry(c, i)
end

local function searchProject()
  if not glue.hasProject() then shell.toast("Open a project first (File menu)", 4, "error"); return end
  lastSearch = selectionOrLast(lastSearch)
  shell.prompt{
    label = "Find in files", text = lastSearch, selectAll = true,
    onSubmit = function(text)
      if text == "" then return end
      lastSearch = text
      local files = {}
      for _, p in ipairs(glue.listFiles()) do files[#files + 1] = p end
      local function read(path)
        local d = ws:find(path)
        if d then return d.buffer:getText() end      -- unsaved edits count
        return glue.fs.read(path)
      end
      local hits, info = Search.run(files, read, text, { max = 500 })
      searchC:clear()
      searchC.root = glue.projectRoot()
      searchC:add(("%d result%s for '%s' in %d files%s"):format(#hits, #hits == 1 and "" or "s", text, info.files,
        info.truncated and " (stopped at 500)" or ""), "info")
      for _, h in ipairs(hits) do
        searchC:add(Search.format(h), "out", h.file, h.line)
        local e = searchC.lines[#searchC.lines]
        e.col, e.len, e.kind = h.col, #text, "result"
      end
      panel.open, panel.tab = true, "search"
      panel.scroll.search, panel.sel.search, panel.follow.search = 0, nil, false
      relayout()
      if #hits == 0 then shell.toast("No results for " .. text, 2, "error")
      else shell.toast(#hits .. " results - click a line (or F8) to jump", 2.5) end
    end,
  }
end

--------------------------------------------------------------------- run game --

local run = { job = nil, running = false, stopping = 0, restart = false, announced = false, tail = 0 }

local function runLine(text, kind) runC:add(text, kind or "info", nil, nil) end

local function finishRun(msg)
  runC:flush()
  run.running, run.stopping, run.job = false, 0, nil
  if msg then runLine(msg, "info") end
end

local function startRun()
  local root = glue.projectRoot()
  if not root then shell.toast("No project to run (File > New Project or Open)", 4, "error"); return end
  local saved, failed = ws:saveAll()
  if failed and failed > 0 then       -- running a stale copy of the game from disk would be confusing: stop here
    shell.toast((failed == 1 and "1 file" or failed .. " files") .. " could not be saved - not running", 5, "error")
    return
  end
  for _, dd in ipairs(ws.docs) do reindex(dd) end
  local job, err = glue.startGame(root)
  if not job then shell.toast("Cannot run: " .. tostring(err), 5, "error"); return end
  runC:clear()
  runC.root = root
  runLine(("[monolith] running  %s %s"):format(glue.loveExe(), root))
  run.job, run.running, run.stopping, run.restart, run.announced, run.tail = job, true, 0, false, false, 0
  panel.open, panel.tab, panel.follow.console = true, "console", true
  panel.sel.console = nil
  relayout()
  shell.toast(("Running %s%s"):format(glue.projectName(), saved > 0 and (" (saved " .. saved .. " file" .. (saved > 1 and "s" or "") .. ")") or ""), 2, "ok")
end

local function stopRun(quiet)
  if not run.running then if not quiet then shell.toast("Nothing is running", 2) end return false end
  if run.stopping > 0 then return true end
  if not glue.stopGame(run.job) then
    -- the pid file is written a moment after launch: try again shortly rather than giving up
    run.stopping = -0.5
    return true
  end
  run.stopping = 1.5
  return true
end

local function runOrRestart()
  if run.running then run.restart = true; stopRun(true) else startRun() end
end

local function togglePanel() panel.open = not panel.open; relayout() end

-- called every frame while Code is the active tool
local function pumpRun(dt)
  if run.stopping < 0 then                                  -- waiting for the pid file
    run.stopping = run.stopping + dt
    if run.stopping >= 0 then
      if glue.stopGame(run.job) then run.stopping = 1.5
      else finishRun("[monolith] could not find the game's process to stop (close its window instead)"); run.restart = false end
    end
  end
  if not run.job then return end
  run.tail = run.tail - dt
  if run.tail > 0 and run.stopping <= 0 then return end
  run.tail = 0.15
  local text = glue.readLog(run.job)
  if text ~= "" then
    local before = #runC.lines
    runC:append(text)
    if not run.announced then
      for i = before + 1, #runC.lines do
        local e = runC.lines[i]
        if e.kind == "error" and e.file then
          run.announced = true
          shell.toast(("Error in %s:%d - F8 jumps there"):format(e.file, e.line), 6, "error")
          panel.open, panel.tab = true, "console"; relayout()
          break
        end
      end
    end
    if text:find("[monolith] game exited", 1, true) then finishRun() end
  end
  if run.stopping > 0 then
    run.stopping = run.stopping - dt
    if run.stopping <= 0 and run.running then finishRun("[monolith] stopped") end
  end
  if not run.running and run.restart then run.restart = false; startRun() end
end

local menu = { open = false, which = 1, sel = 1, subs = {} }
-- menu.sel is the highlighted row of the first dropdown. menu.subs[k] = { sel = n } is an open
-- flyout (a dropdown to the right of the row that opened it): subs[1] is level 2, subs[2] level 3.
local menuRects = {}          -- { labels = { {x,y,w,h}... }, drops = { {x,y,w,h}... }, drop = drops[1], rowH = n }

local function has() return doc() ~= nil end

local function toggleExplorer()
  explorer.open = not explorer.open
  if explorer.open then explorer:refresh() end
  relayout()
end

-------------------------------------------------------------------- options --
-- Options > Code Color        pick a color for each part of the code text (words only: a list of
--                             color names, or a custom #RRGGBB)
-- Options > Suite Themes      the look of the whole Code page (backdrop, bars, panels). Onyx is the original.
-- Options > Suite Font        the typeface of the whole suite (bars, Code, prompts)  -- glue.lua "suite" slot
-- Options > Map Editor Font   the typeface inside the Map tool only                  -- glue.lua "map" slot
-- Options > Map Editor Themes the colors AROUND the map (panels, header, buttons); never the map itself
-- Options > Hints             On / Off: the Map "Start here" card and the UI editor's 3-page tutorial (glue.hints)
-- Options > VSync             On / Off (suite/framerate.lua). On = the display paces the window.
-- Options > Frame Limit       60 / 144 / 240 / 360 / 500 fps. Only selectable while VSync is Off; there is no
--                             "unlimited" choice (suite/framerate.lua explains why).
-- Saved to monolith_code_options.txt in LÖVE's save folder.

local View = code.View
-- the wave pattern sits between the editor's background and its text (the tint follows the Suite Theme)
View.underlay = function(x, y, w, h) WaveBG.draw(x, y, w, h, C.line) end
local OPTIONS_PATH = "monolith_code_options.txt"

local function copyColor(c) return { c[1], c[2], c[3], c[4] or 1 } end
local function clamp01(v) return math.max(0, math.min(1, v)) end
local function shade(c, add, a) return { clamp01(c[1] + add), clamp01(c[2] + add), clamp01(c[3] + add), a or 1 } end
local function scale(c, k, a) return { clamp01(c[1] * k), clamp01(c[2] * k), clamp01(c[3] * k), a or 1 } end

local themes = require("suite.themes")
local MapTool = require("suite.tools.map")
local FrameRate = require("suite.framerate")

-- the parts of the code text that can be recolored: theme key(s) in code/view.lua
local TOKENS = {
  { id = "text",     label = "Text",      keys = { "text", "name" } },
  { id = "keyword",  label = "Keywords",  keys = { "keyword" } },
  { id = "builtin",  label = "Functions", keys = { "builtin" } },
  { id = "number",   label = "Numbers",   keys = { "number" } },
  { id = "string",   label = "Strings",   keys = { "string" } },
  { id = "comment",  label = "Comments",  keys = { "comment" } },
  { id = "operator", label = "Operators", keys = { "operator" } },
  { id = "bracket",  label = "Brackets",  keys = { "bracket" } },
}

local PRESETS = {
  { "White", 235, 238, 245 }, { "Silver", 180, 186, 198 }, { "Grey", 125, 132, 148 },
  { "Red", 240, 100, 100 }, { "Orange", 245, 160, 90 }, { "Amber", 245, 205, 90 },
  { "Green", 130, 215, 120 }, { "Mint", 110, 225, 180 }, { "Cyan", 90, 215, 225 },
  { "Sky", 110, 180, 255 }, { "Blue", 100, 130, 245 }, { "Violet", 190, 140, 245 }, { "Pink", 245, 140, 200 },
}

local SYNTAX_DEFAULT = {}                         -- the shipped code colors, captured once
for _, t in ipairs(TOKENS) do SYNTAX_DEFAULT[t.id] = copyColor(View.theme[t.keys[1]]) end

local look = { theme = "onyx", mapTheme = "onyx", colors = {} }   -- colors[tokenId] = { r, g, b, 1 } (only the customized ones)

local themeById = themes.byId

local function toHex(c)
  return ("#%02X%02X%02X"):format(math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

local function parseHex(s)
  local h = tostring(s or ""):match("^%s*#?(%x%x%x%x%x%x)%s*$")
  if not h then return nil end
  return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, 1 }
end

local function tokenColor(tok) return look.colors[tok.id] or SYNTAX_DEFAULT[tok.id] end

-- push the current choices into the live palette (in place: the Explorer and every open view share these tables)
local function applyLook()
  local th = themeById(look.theme).code
  for k, c in pairs(th.chrome) do C[k] = copyColor(c) end
  for k, c in pairs(th.view) do View.theme[k] = copyColor(c) end
  for _, t in ipairs(TOKENS) do
    for _, key in ipairs(t.keys) do View.theme[key] = copyColor(tokenColor(t)) end
  end
  MapTool.applyTheme(look.mapTheme)
end

local function saveLook()
  local lines = { "theme=" .. look.theme, "maptheme=" .. look.mapTheme, "hints=" .. (glue.hintsOn() and "on" or "off"),
                  "waves=" .. WaveBG.level() }
  if glue.fontChoice.suite then lines[#lines + 1] = "suitefont=" .. glue.fontChoice.suite end
  if glue.fontChoice.map then lines[#lines + 1] = "mapfont=" .. glue.fontChoice.map end
  if glue.fontSize ~= glue.DEFAULT_SIZE then lines[#lines + 1] = "fontsize=" .. glue.fontSize end
  for _, t in ipairs(TOKENS) do
    if look.colors[t.id] then lines[#lines + 1] = "color." .. t.id .. "=" .. toHex(look.colors[t.id]) end
  end
  for _, l in ipairs(FrameRate.optionLines()) do lines[#lines + 1] = l end
  pcall(love.filesystem.write, OPTIONS_PATH, table.concat(lines, "\n") .. "\n")
  if shell and shell.broadcast then shell.broadcast("settings") end     -- other windows re-read the file
end

local function loadLook(reload)
  look = { theme = "onyx", mapTheme = "onyx", colors = {} }
  local ok, text = pcall(function()
    if love.filesystem.getInfo(OPTIONS_PATH) then return love.filesystem.read(OPTIONS_PATH) end
  end)
  local savedVSync, savedLimit
  local hints, suiteFont, mapFont, fontSize = true, nil, nil, glue.DEFAULT_SIZE
  local waves = "subtle"
  if ok and text then
    for line in text:gmatch("[^\r\n]+") do
      local k, v = line:match("^([%w_.]+)=(.+)$")
      if k == "vsync" then savedVSync = v
      elseif k == "framelimit" then savedLimit = v
      elseif k == "theme" then look.theme = themeById(v).id
      elseif k == "maptheme" then look.mapTheme = themeById(v).id
      elseif k == "hints" then hints = (v ~= "off")
      elseif k == "waves" then waves = v
      -- Bold Pixels is reserved for the MONOLITH label now; an old saved "suitefont=boldpixels" (the previous
      -- default) must not keep the Code suite on it, so it is read as "no choice" = the JetBrains default.
      elseif k == "suitefont" then if v ~= "boldpixels" then suiteFont = v end
      elseif k == "mapfont" then mapFont = v
      elseif k == "fontsize" then fontSize = tonumber(v) or fontSize
      elseif k and k:match("^color%.") then
        local id, c = k:sub(7), parseHex(v)
        for _, t in ipairs(TOKENS) do if t.id == id and c then look.colors[id] = c end end
      end
    end
  end
  -- Only what really changed is applied, so a reload (another window changed an option) does not rebuild fonts
  -- or bring back a hint card that was put away with GOT IT.
  if not reload then glue.setHints(true) end
  if glue.hintsOn() ~= hints then glue.setHints(hints) end
  if glue.fontChoice.suite ~= suiteFont then glue.setFontChoice("suite", suiteFont) end
  if glue.fontChoice.map ~= mapFont then glue.setFontChoice("map", mapFont); MapTool.refreshFont() end
  if glue.fontSize ~= fontSize then glue.setFontSize(fontSize); relayout(); MapTool.refreshFont() end
  -- limit first, then VSync: anything unreadable becomes On / 60, never "unlimited"
  FrameRate.restore(savedVSync, savedLimit)
  if not WaveBG.setLevel(waves) then WaveBG.setLevel("subtle") end
  applyLook()
end

local function setTheme(id)
  look.theme = id; applyLook(); saveLook()
end

local function setMapTheme(id)
  look.mapTheme = id; applyLook(); saveLook()
end

local function setFontSizePx(px)
  glue.setFontSize(px)
  relayout()
  MapTool.refreshFont()
  saveLook()
end

local function setFont(slot, id)
  glue.setFontChoice(slot, id)
  relayout()
  MapTool.refreshFont()
  saveLook()
end

local function setTokenColor(tok, c)
  look.colors[tok.id] = c and copyColor(c) or nil
  applyLook(); saveLook()
end

local function sameColor(a, b)
  return math.abs(a[1] - b[1]) < 0.01 and math.abs(a[2] - b[2]) < 0.01 and math.abs(a[3] - b[3]) < 0.01
end

local function customHex(tok)
  shell.prompt{
    label = "Custom color for " .. tok.label:lower() .. " (#RRGGBB)", text = toHex(tokenColor(tok)),
    onSubmit = function(text)
      local c = parseHex(text)
      if not c then shell.toast("Type a color like #C78FF5", 3, "error"); return "keep" end
      setTokenColor(tok, c)
    end,
  }
end

local function colorItems(tok)
  local items, cur = {}, tokenColor(tok)
  for _, p in ipairs(PRESETS) do
    local c = { p[2] / 255, p[3] / 255, p[4] / 255, 1 }
    items[#items + 1] = { label = p[1], key = sameColor(c, cur) and "current" or "", enabled = true,
                          run = function() setTokenColor(tok, c) end }
  end
  items[#items + 1] = { label = "Custom Hex...", key = "", enabled = true, run = function() customHex(tok) end }
  items[#items + 1] = { label = "Default", key = "", enabled = look.colors[tok.id] ~= nil, run = function() setTokenColor(tok, nil) end }
  return items
end

local function codeItems()
  local items = {}
  for _, t in ipairs(TOKENS) do
    items[#items + 1] = { label = t.label, key = toHex(tokenColor(t)), enabled = true, sub = function() return colorItems(t) end }
  end
  items[#items + 1] = { label = "Reset Code Colors", key = "", enabled = next(look.colors) ~= nil,
                        run = function() look.colors = {}; applyLook(); saveLook() end }
  return items
end

local function themeItems()
  local items = {}
  for _, t in ipairs(themes.list) do
    items[#items + 1] = { label = t.name, key = look.theme == t.id and "current" or "", enabled = true, run = function() setTheme(t.id) end }
  end
  return items
end

local function mapThemeItems()
  local items = {}
  for _, t in ipairs(themes.list) do
    items[#items + 1] = { label = t.name, key = look.mapTheme == t.id and "current" or "", enabled = true, run = function() setMapTheme(t.id) end }
  end
  return items
end

-- Options > Hints: On shows the first-run tips (each until you press GOT IT), Off never shows them.
-- Choosing On, even when it is already On, brings back hints you put away this session.
local function setHints(on)
  glue.setHints(on); saveLook()
  shell.toast(on and "Hints on" or "Hints off", 2)
end

local function hintItems()
  local on = glue.hintsOn()
  return {
    { label = "On",  key = on and "current" or "",     enabled = true, run = function() setHints(true) end },
    { label = "Off", key = (not on) and "current" or "", enabled = true, run = function() setHints(false) end },
  }
end

-- Options > Background Waves: the moving line pattern behind the Code editor text (GPU)
local function setWaves(id)
  WaveBG.setLevel(id); saveLook()
  shell.toast("Background waves: " .. id, 2)
end

local function waveItems()
  local items = {}
  for _, l in ipairs(WaveBG.levels) do
    items[#items + 1] = { label = l.name, key = WaveBG.level() == l.id and "current" or "", enabled = true,
                          run = function() setWaves(l.id) end }
  end
  return items
end

-- Options > VSync: On = the display paces the window. Off = Monolith paces it to the Frame Limit below.
local function setVSyncOption(on)
  local ok, why = FrameRate.setVSync(on)
  saveLook()
  if not ok then shell.toast("VSync: " .. tostring(why or "the display did not take the VSync change") .. " (Frame Limit " .. FrameRate.limit() .. " is holding the speed)", 5, "error"); return end
  shell.toast(on and "VSync on" or ("VSync off - Frame Limit " .. FrameRate.limit() .. " fps"), 2.5)
end

local function vsyncItems()
  local on = FrameRate.vsyncOn()
  return {
    { label = "On",  key = on and "current" or "",     enabled = true, run = function() setVSyncOption(true) end },
    { label = "Off", key = (not on) and "current" or "", enabled = true, run = function() setVSyncOption(false) end },
  }
end

-- Options > Frame Limit: 60 / 144 / 240 / 360 / 500. Every row is only enabled while VSync is Off
-- (and FrameRate.setLimit refuses it again if anything else tries). There is no unlimited row.
local function setFrameLimitOption(n)
  local ok, why = FrameRate.setLimit(n)
  if not ok then shell.toast(tostring(why), 4, "error"); return end
  saveLook()
  shell.toast("Frame Limit " .. n .. " fps", 2.5)
end

local function frameLimitItems()
  local items, cur, free = {}, FrameRate.limit(), FrameRate.limitSelectable()
  for _, n in ipairs(FrameRate.LIMITS) do
    items[#items + 1] = { label = n .. " fps", key = cur == n and "current" or "", enabled = free, run = function() setFrameLimitOption(n) end }
  end
  return items
end

-- the 12 fonts of ultimate_ui/fonts/, for one font slot ("suite" or "map")
local function fontItems(slot)
  local items, cur = {}, glue.fontIdOf(slot)
  for _, f in ipairs(glue.FONT_CHOICES) do
    items[#items + 1] = { label = f.name, key = cur == f.id and "current" or "", enabled = true, run = function() setFont(slot, f.id) end }
  end
  return items
end

-- Options > Suite Font Size: one size for the Code tool and the Map editor (not the MONOLITH label)
local function fontSizeItems()
  local items = {}
  for _, px in ipairs(glue.FONT_SIZES) do
    local label = tostring(px) .. (px == glue.DEFAULT_SIZE and "  (default)" or "")
    items[#items + 1] = { label = label, key = glue.fontSize == px and "current" or "", enabled = true, run = function() setFontSizePx(px) end }
  end
  return items
end

----------------------------------------------------------------------- menus --

local MENUS = {
  { name = "File", key = "f", items = function() return {
    { label = "New File",       key = "Ctrl+N",       enabled = true, run = newFile },
    { label = "New Project...", key = "Ctrl+Shift+N", enabled = true, run = newProject },
    { label = "Open...",        key = "Ctrl+O",       enabled = true, run = openFromProject },
    { label = "Save",           key = "Ctrl+S",       enabled = has(), run = saveActive },
    { label = "Save As...",     key = "Ctrl+Shift+S", enabled = has(), run = saveAs },
    { label = "Show Projects Folder", key = "",       enabled = true, run = showProjectsFolder },
  } end },
  { name = "Edit", key = "e", items = function() return {
    { label = "Find...",           key = "Ctrl+F",       enabled = has(), run = openFind },
    { label = "Find Next",         key = "F3",           enabled = has(), run = function() if lastFind == "" then openFind() else doFind(false) end end },
    { label = "Replace...",        key = "Ctrl+H",       enabled = has(), run = openReplace },
    { label = "Find in Files...",  key = "Ctrl+Shift+F", enabled = true,  run = searchProject },
    { label = "Go to Line...",     key = "Ctrl+G",       enabled = has(), run = gotoLine },
    { label = "Autocomplete",      key = "Ctrl+Space",   enabled = has(), run = function() updateAC(true) end },
  } end },
  { name = "View", key = "v", items = function() return {
    { label = "Explorer",          key = "Ctrl+B",    enabled = true, run = toggleExplorer },
    { label = "Refresh Explorer",  key = "",          enabled = true, run = function() explorer.open = true; explorer:refresh(); relayout() end },
    { label = "Show / Hide Panel", key = "Ctrl+`",    enabled = true, run = togglePanel },
  } end },
  { name = "Run", key = "r", items = function() return {
    { label = "Run Project",       key = "F5",        enabled = true,         run = function() if run.running then runOrRestart() else startRun() end end },
    { label = "Restart",           key = "Ctrl+F5",   enabled = run.running,  run = runOrRestart },
    { label = "Stop",              key = "Shift+F5",  enabled = run.running,  run = function() stopRun() end },
    { label = "Show / Hide Panel", key = "Ctrl+`",    enabled = true,         run = togglePanel },
    { label = "Next Error / Result", key = "F8",      enabled = true,         run = function() stepJump(1) end },
    { label = "Build .love...",    key = "Alt+4",     enabled = true,         run = function() if shell.tool("build") then shell.switch("build") end end },
  } end },
  { name = "Options", key = "o", items = function() return {
    { label = "Code Color",         key = "", enabled = true, sub = codeItems },
    { label = "Suite Themes",       key = "", enabled = true, sub = themeItems },
    { label = "Suite Font",         key = "", enabled = true, sub = function() return fontItems("suite") end },
    { label = "Map Editor Font",    key = "", enabled = true, sub = function() return fontItems("map") end },
    { label = "Suite Font Size",    key = "", enabled = true, sub = fontSizeItems },
    { label = "Map Editor Themes",  key = "", enabled = true, sub = mapThemeItems },
    { label = "Hints",              key = glue.hintsOn() and "On" or "Off", enabled = true, sub = hintItems },
    { label = "VSync",              key = FrameRate.vsyncOn() and "On" or "Off", enabled = true, sub = vsyncItems },
    { label = "Frame Limit",        key = FrameRate.limitSelectable() and tostring(FrameRate.limit()) or "",
      enabled = FrameRate.limitSelectable(), sub = frameLimitItems,
      note = "Frame Limit needs VSync Off (Options > VSync > Off). It is " .. FrameRate.limit() .. " fps while you use VSync." },
    { label = "Background Waves",   key = (WaveBG.level():gsub("^%l", string.upper)), enabled = true, sub = waveItems },
  } end },
}

local function menuItems() return MENUS[menu.which].items() end

local function inRect(x, y, r) return r and x >= r[1] and x < r[1] + r[3] and y >= r[2] and y < r[2] + r[4] end

-- level 1 = the dropdown under the label; level 2+ = flyouts opened by rows that have a `sub`
local function menuDepth() return 1 + #menu.subs end
local function levelSel(k) if k == 1 then return menu.sel end; return menu.subs[k - 1] and menu.subs[k - 1].sel end
local function levelItems(k)
  if k == 1 then return menuItems() end
  local parent = levelItems(k - 1)[levelSel(k - 1)]
  return parent and parent.sub and parent.sub() or {}
end

local function firstEnabled(items)
  for i, it in ipairs(items) do if it.enabled then return i end end
  return 1
end

local function openMenu(which)
  menu.open, menu.which = true, which or menu.which
  menu.subs = {}
  menu.sel = firstEnabled(menuItems())
end

-- highlight row i of level k and close deeper flyouts. With `openSub` (mouse hover) the flyout of a row
-- that has a `sub` opens right away; with the arrow keys it opens on Right / Enter instead.
local function setLevelSel(k, i, openSub)
  local it = levelItems(k)[i]
  if not it then return end
  if levelSel(k) == i and (#menu.subs >= k or not (openSub and it.sub)) then return end
  if k == 1 then menu.sel = i else menu.subs[k - 1].sel = i end
  for j = #menu.subs, k, -1 do menu.subs[j] = nil end
  if openSub and it.sub then menu.subs[k] = { sel = firstEnabled(it.sub()) } end
end

-- (level, row) under the mouse, or nil
local function menuRowAt(x, y)
  if not menu.open then return nil end
  for k = #(menuRects.drops or {}), 1, -1 do
    local r = menuRects.drops[k]
    if inRect(x, y, r) then
      local i = math.floor((y - r[2] - 2) / menuRects.rowH) + 1
      if levelItems(k)[i] then return k, i end
      return nil
    end
  end
  return nil
end

-- activate row i of level k: a row with a flyout opens it, anything else runs and closes the menu
local function runMenuItem(k, i)
  local it = levelItems(k)[i]
  if not it then menu.open = false; return end
  if it.sub then
    if it.enabled then
      for j = #menu.subs, k, -1 do menu.subs[j] = nil end
      if k == 1 then menu.sel = i else menu.subs[k - 1].sel = i end
      menu.subs[k] = { sel = firstEnabled(it.sub()) }
    elseif it.note then
      shell.toast(it.note, 3)               -- a greyed-out row can say why it is greyed out
    end
    return
  end
  menu.open = false                       -- close first: the action may open a prompt
  if it.enabled then it.run() end
end

local function menuStep(dir)
  local k = menuDepth()
  local items, i = levelItems(k), levelSel(k) or 1
  for _ = 1, #items do
    i = (i - 1 + dir) % #items + 1
    if items[i].enabled then setLevelSel(k, i); return end
  end
end

local function drawMenuBar(d, x, y, w, th)
  local host = glue.host
  d.rect(x, y, w, th, C.bar)
  menuRects.labels = {}
  local lx = x
  for i, m in ipairs(MENUS) do
    local lw = glue.textWidth(m.name) + 20
    menuRects.labels[i] = { lx, y, lw, th }
    local on = menu.open and menu.which == i
    if on then d.rect(lx, y, lw, th, C.menuSel) end
    d.text(m.name, lx + 10, y + (th - host.lineHeight) / 2, on and C.text or C.dim)
    lx = lx + lw
  end
  if run.running then
    local label = run.stopping ~= 0 and "stopping..." or "game running"
    d.text(label, x + w - glue.textWidth(label) - 12, y + (th - host.lineHeight) / 2, C.ok)
  end
end

local function keyText(it) return it.key .. (it.sub and (it.key ~= "" and "  >" or ">") or "") end

local function drawMenuDrop(d, y, th)
  if not menu.open then menuRects.drop, menuRects.drops = nil, nil; return end
  local host = glue.host
  local rowH = host.lineHeight + 6
  local bottom, right = rect[2] + rect[4], rect[1] + rect[3]
  menuRects.drops, menuRects.rowH = {}, rowH
  for k = 1, menuDepth() do
    local items = levelItems(k)
    local widest = 0
    for _, it in ipairs(items) do
      widest = math.max(widest, glue.textWidth(it.label) + glue.textWidth("    " .. keyText(it)))
    end
    local dw, dh = widest + 28, #items * rowH + 4
    local dx, dy
    if k == 1 then
      dx, dy = menuRects.labels[menu.which][1], y + th
    else
      local p = menuRects.drops[k - 1]
      dx, dy = p[1] + p[3], p[2] + (levelSel(k - 1) - 1) * rowH
      if dx + dw > right then dx = p[1] - dw end           -- no room on the right: open to the left
    end
    if dy + dh + 2 > bottom then dy = math.max(y + th, bottom - dh - 2) end
    menuRects.drops[k] = { dx, dy, dw, dh }
    d.rect(dx - 1, dy - 1, dw + 2, dh + 2, C.line)
    d.rect(dx, dy, dw, dh, C.menu)
    for i, it in ipairs(items) do
      local ry = dy + 2 + (i - 1) * rowH
      if i == levelSel(k) and it.enabled then d.rect(dx, ry, dw, rowH, C.menuSel) end
      local col = it.enabled and C.text or C.dim
      d.text(it.label, dx + 12, ry + (rowH - host.lineHeight) / 2, col)
      local kt = keyText(it)
      d.text(kt, dx + dw - 12 - glue.textWidth(kt), ry + (rowH - host.lineHeight) / 2, C.dim)
    end
  end
  menuRects.drop = menuRects.drops[1]
end

-- the view fired a non-editing command (see CodeView.keymap)
function Code.onCommand(cmd, d)
  if cmd == "save" then
    if not d.path then saveAs(); return end
    if d.buffer:isModified() then shell.toast("Save failed (is the location writable?)", 4, "error")
    elseif d.error then sfx.play("syntax"); reindex(d); shell.toast(("Saved - syntax error line %d: %s"):format(d.error.line, d.error.message), 5, "error", true)
    else sfx.play("save"); reindex(d); shell.toast("Saved " .. ws:name(d), 1.5, "ok") end
  elseif cmd == "find" then openFind()
  elseif cmd == "findNext" then if lastFind == "" then openFind() else doFind(false) end
  elseif cmd == "findPrev" then if lastFind == "" then openFind() else doFind(true) end
  elseif cmd == "gotoLine" then gotoLine()
  elseif cmd == "complete" then updateAC(true); if not ac then shell.toast("No suggestions here", 1.5) end
  end
end

--------------------------------------------------------------------- tool API --

-- forget everything that was cached from the previous project
local function resetProjectState()
  ws.root = glue.projectRoot()
  armedClose, armedT, lastFind, lastSearch = nil, 0, "", ""
  menu.open = false
  ac = nil
  index = Complete.newIndex()
  indexQueue, indexPending = nil, true
  runC:clear(); searchC:clear()
  runC.root, searchC.root = glue.projectRoot(), glue.projectRoot()
  panel.scroll.console, panel.scroll.search, panel.sel.console, panel.sel.search = 0, 0, nil, nil
  panel.follow.console, panel.follow.search = true, true
  if explorer then explorer.expanded, explorer.scroll = {}, 0; explorer:refresh() end
end

-- startup: one untitled file, no project
function Code.load(sh)
  shell = sfx.wrap(sh)          -- toast(..., "error") also plays the error sound
  ws = code.Workspace.new(glue.host, { root = glue.projectRoot(), onCommand = Code.onCommand })
  explorer = Explorer.new{
    theme = C,
    onOpen = function(path) openPath(path) end,
    onOpenProject = function(name) shell.openProject(name) end,
    onNote = function(text) shell.toast(text, 3) end,
    isModified = function(path) local dd = ws:find(path); return dd ~= nil and dd.buffer:isModified() end,
    activePath = function() return ws.active and ws.active.path end,
  }
  loadLook()
  resetProjectState()
  local d = ws:newFile(SCRATCH)
  d.buffer:setCursor(2, 0)
  relayout()
end

-- Tabs that were saved in the old project close (the shell made sure they are not modified).
-- Untitled tabs, and `keep` (a file being saved into the new project), stay.
function Code.projectChanged(_, keep)
  if run.running then glue.stopGame(run.job) end      -- a game from the old project must not keep running
  run.job, run.running, run.stopping, run.restart = nil, false, 0, false
  if keep then keep.path, keep.title = nil, keep.title or "untitled" end   -- saveInto gives it its new path
  for i = #ws.docs, 1, -1 do
    local d = ws.docs[i]
    if d.path then ws:close(d, true) end
  end
  if keep then ws.active = keep end
  resetProjectState()
  relayout()
end

-- Another tool wrote files into the project / backup folder (the UI editor's export): show them on the next frame.
function Code.refreshExplorer()
  exploreT = 99
  if explorer then explorer:refresh() end
end

function Code.blocksSwitch(keep)
  for _, d in ipairs(ws.docs) do
    if d ~= keep and d.path and d.buffer:isModified() then return true end
  end
  return false
end

function Code.enter()
  if explorer then explorer:refresh() end
  savedRepeat = love.keyboard.hasKeyRepeat()
  love.keyboard.setKeyRepeat(true)
end

function Code.leave()
  love.keyboard.setKeyRepeat(savedRepeat)
  menu.open = false
  ac = nil
end

function Code.layout(x, y, w, h)
  rect = { x, y, w, h }
  relayout()
end

function Code.update(dt)
  local d = doc()
  if d then d.view:update(dt) end
  if armedT > 0 then armedT = armedT - dt; if armedT <= 0 then armedClose = nil end end
  stepIndex()
  pumpRun(dt)
  pollT = pollT + dt
  exploreT = exploreT + dt
  if exploreT >= 1.5 then exploreT = 0; if explorer.open then explorer:refresh() end end
  if pollT >= 1 then
    pollT = 0
    for _, r in ipairs(ws:checkExternal()) do
      local name = ws:name(r.doc)
      if r.result == "reloaded" then shell.toast(name .. " changed on disk - reloaded (Ctrl+Z undoes)", 3)
      else shell.toast(name .. " changed on disk but you have unsaved edits", 5, "error") end
    end
  end
end

-------------------------------------------------------------------- drawing --

local KIND_COLOR = { error = C.error, info = C.info, result = C.text, out = C.text }

local function drawPanel(d, x, y, w)
  local host = glue.host
  local th, lh = tabH(), host.lineHeight
  local total, rows = panelH()
  if total == 0 then panelRects = {}; return end
  d.rect(x, y, w, total, C.panel)
  d.rect(x, y, w, 1, C.line)
  -- header: tabs on the left, buttons on the right
  d.rect(x, y + 1, w, th - 1, C.tab)
  panelRects = { tabs = {}, buttons = {}, body = { x, y + th, w, rows * lh } }
  local tx = x
  for _, t in ipairs({ { "console", "Console" }, { "search", "Search" } }) do
    local label = t[2]
    if t[1] == "search" and #searchC.lines > 0 then label = label .. " (" .. math.max(0, #searchC.lines - 1) .. ")" end
    local tw = glue.textWidth(label) + 20
    local on = panel.tab == t[1]
    if on then d.rect(tx, y + 1, tw, th - 1, C.tabActive); d.rect(tx, y + th - 2, tw, 2, C.line) end
    d.text(label, tx + 10, y + 1 + (th - 1 - lh) / 2, on and C.text or C.dim)
    panelRects.tabs[t[1]] = { tx, y, tw, th }
    tx = tx + tw + 1
  end
  local btns = {}
  if panel.tab == "console" then
    btns = { { "run", run.running and "Restart" or "Run F5" }, { "stop", "Stop", not run.running }, { "clear", "Clear" }, { "close", "x" } }
  else
    btns = { { "clear", "Clear" }, { "close", "x" } }
  end
  local bx = x + w
  for i = #btns, 1, -1 do
    local b = btns[i]
    local bw = glue.textWidth(b[2]) + 16
    bx = bx - bw - 2
    d.text(b[2], bx + 8, y + 1 + (th - 1 - lh) / 2, b[3] and C.dim or C.text)
    panelRects.buttons[#panelRects.buttons + 1] = { id = b[1], r = { bx, y, bw, th }, disabled = b[3] }
  end

  -- body
  local c = panelConsole()
  local n = #c.lines
  local maxScroll = math.max(0, n - rows)
  if panel.follow[panel.tab] then panel.scroll[panel.tab] = maxScroll end
  local sc = math.max(0, math.min(panel.scroll[panel.tab], maxScroll))
  panel.scroll[panel.tab] = sc
  local by = y + th
  d.clip(x, by, w, rows * lh)
  if n == 0 then
    local hint = panel.tab == "console" and "Press F5 to run the project. Its output appears here." or "Ctrl+Shift+F searches every file in the project."
    d.text(hint, x + 10, by + 2, C.dim)
  end
  for r = 1, rows do
    local i = sc + r
    local e = c.lines[i]
    if not e then break end
    local ly = by + (r - 1) * lh
    if panel.sel[panel.tab] == i then d.rect(x, ly, w, lh, C.menuSel) end
    local col = KIND_COLOR[e.kind] or C.text
    if e.kind == "result" then
      local head = e.text:match("^(.-:%d+:)") or ""
      d.text(head, x + 8, ly, C.info)
      d.text(e.text:sub(#head + 1), x + 8 + glue.textWidth(head), ly, col)
    else
      d.text(e.text, x + 8, ly, col)
    end
  end
  d.unclip()
  if maxScroll > 0 then                                     -- scrollbar
    local bh = math.max(12, (rows * lh) * rows / n)
    local bar = by + (rows * lh - bh) * (sc / maxScroll)
    d.rect(x + w - 4, bar, 3, bh, C.line)
  end
end

local KIND_TAG = { api = "api", keyword = "kw", ["local"] = "", member = "", project = "" }

local function drawAC(d)
  if not ac then return end
  local cur = doc()
  if not cur then return end
  local v, host = cur.view, glue.host
  local lh, cw = host.lineHeight, host.charWidth
  local rows = math.min(8, #ac.items)
  local first = math.max(1, math.min(ac.sel - rows + 1, #ac.items - rows + 1))
  local widest = 0
  for i = first, first + rows - 1 do
    local it = ac.items[i]
    widest = math.max(widest, #it.text + (KIND_TAG[it.kind] ~= "" and (#KIND_TAG[it.kind] + 3) or 0))
  end
  local pw, ph = widest * cw + 20, rows * lh + 4
  local px, py = v:xOf(ac.line, ac.startCol), v:yOf(ac.line) + lh
  if py + ph > v.y + v.h then py = v:yOf(ac.line) - ph end     -- no room below: open upwards
  px = math.max(v.x, math.min(px, v.x + v.w - v:scrollbarWidth() - pw))   -- never over the scrollbar
  d.rect(px - 1, py - 1, pw + 2, ph + 2, C.line)
  d.rect(px, py, pw, ph, C.menu)
  for r = 1, rows do
    local i = first + r - 1
    local it = ac.items[i]
    local ry = py + 2 + (r - 1) * lh
    if i == ac.sel then d.rect(px, ry, pw, lh, C.menuSel) end
    d.text(it.text, px + 8, ry, C.text)
    local tag = KIND_TAG[it.kind]
    if tag ~= "" then d.text(tag, px + pw - 8 - #tag * cw, ry, C.dim) end
  end
  ac.rect = { px, py, pw, ph, lh }
end

function Code.draw(x, y, w, h)
  if rect[1] ~= x or rect[2] ~= y or rect[3] ~= w or rect[4] ~= h then rect = { x, y, w, h } end
  local ex, ey, ew, eh = expectedRect()
  local r = ws.rect
  if r[1] ~= ex or r[2] ~= ey or r[3] ~= ew or r[4] ~= eh then relayout() end
  local d, host = glue.draw, glue.host
  d.rect(x, y, w, h, C.bg)

  local th = tabH()
  drawMenuBar(d, x, y, w, th)

  local sw = sideW()
  if sw > 0 then explorer:draw(d, x, y + th, sw, h - th) else explorer.geom = nil end
  x, w = x + sw, w - sw                       -- everything below lives right of the sidebar

  -- doc tab strip (second row)
  local ty = y + th
  d.rect(x, ty, w, th, C.tab)
  tabRects = {}
  local tx = x
  for _, t in ipairs(ws:tabs()) do
    local label = t.name .. (t.modified and " *" or "")
    local tw = glue.textWidth(label) + 20 + TAB_X_W
    if t.active then
      d.rect(tx, ty, tw, th, C.tabActive)
      d.rect(tx, ty + th - 2, tw, 2, C.line)
    end
    d.text(label, tx + 10, ty + (th - host.lineHeight) / 2,
           t.doc.error and C.error or (t.active and C.text or C.dim))
    local xr = { tx + tw - TAB_X_W - 2, ty, TAB_X_W + 2, th }      -- the close "x" hit area
    if hoverX >= tx and hoverX < tx + tw and hoverY >= ty and hoverY < ty + th then
      local onX = inRect(hoverX, hoverY, xr)
      if onX then d.rect(xr[1] + 1, ty + 3, xr[3] - 2, th - 6, C.menuSel) end
      d.text("x", xr[1] + (xr[3] - glue.textWidth("x")) / 2, ty + (th - host.lineHeight) / 2, onX and C.text or C.dim)
    end
    tabRects[#tabRects + 1] = { x = tx, w = tw, doc = t.doc, xr = xr }
    tx = tx + tw + 1
  end

  local cur = doc()
  if cur then
    cur.view.focused = not menu.open
    cur.view:draw(d)
  else
    WaveBG.draw(x, y + 2 * th, w, h - 2 * th - panelH(), C.line)
    local msg = { "No file open", "", "Ctrl+N        new file", "Ctrl+Shift+N  new project", "Ctrl+O        open from a project", "Ctrl+B        show / hide the Explorer", "Alt+F         File menu" }
    for i, line in ipairs(msg) do
      d.text(line, x + 40, y + 2 * th + 40 + (i - 1) * host.lineHeight, i == 1 and C.text or C.dim)
    end
  end

  drawPanel(d, x, y + h - panelH(), w)
  drawAC(d)
  drawMenuDrop(d, y, th)      -- last: the dropdown sits on top of everything
end

function Code.status()
  local cur = doc()
  local s
  if not cur then s = "No file open"
  else
    s = ("%s    Ln %d, Col %d    %d lines"):format(ws:name(cur), cur.buffer.cl, cur.buffer.cc + 1, cur.buffer:lineCount())
    if cur.error then s = s .. ("    !! line %d: %s"):format(cur.error.line, cur.error.message) end
  end
  s = (glue.projectName() and ("[" .. glue.projectName() .. "]  ") or "[no project]  ") .. s
  if run.running then s = s .. "    [game running - Shift+F5 stops]" end
  return s
end

function Code.dirty()
  for _, dd in ipairs(ws.docs) do if dd.buffer:isModified() then return true end end
  return false
end

----------------------------------------------------------------------- input --

local MODIFIER_KEY = { lctrl = 1, rctrl = 1, lshift = 1, rshift = 1, lalt = 1, ralt = 1, lgui = 1, rgui = 1, capslock = 1 }

local function menuKey(key, mods)
  if key == "escape" then
    if #menu.subs > 0 then menu.subs[#menu.subs] = nil else menu.open = false end
    return
  end
  for i, m in ipairs(MENUS) do
    if mods.alt and key == m.key then
      if menu.open and menu.which == i then menu.open = false else openMenu(i) end
      return
    end
  end
  if key == "up" then menuStep(-1)
  elseif key == "down" then menuStep(1)
  elseif key == "left" then
    if #menu.subs > 0 then menu.subs[#menu.subs] = nil else openMenu((menu.which - 2) % #MENUS + 1) end
  elseif key == "right" then
    local k = menuDepth()
    local it = levelItems(k)[levelSel(k)]
    if it and it.sub and it.enabled then runMenuItem(k, levelSel(k)) else openMenu(menu.which % #MENUS + 1) end
  elseif key == "return" or key == "kpenter" then runMenuItem(menuDepth(), levelSel(menuDepth())) end
end

function Code.keypressed(key, sc, isrepeat, mods)
  mods = mods or glue.mods()
  if menu.open then menuKey(key, mods); return end        -- the open menu owns the keyboard
  if mods.alt and not mods.ctrl then
    for i, m in ipairs(MENUS) do
      if key == m.key and not isrepeat then openMenu(i); return end
    end
  end

  -- autocomplete popup keys come before the editor's own (Tab / Enter / arrows would otherwise edit)
  if ac then
    if key == "escape" then closeAC(); return
    elseif key == "up" and not mods.ctrl then ac.sel = (ac.sel - 2) % #ac.items + 1; ac.touched = true; return
    elseif key == "down" and not mods.ctrl then ac.sel = ac.sel % #ac.items + 1; ac.touched = true; return
    elseif key == "tab" and not mods.shift then acceptAC(); return
    elseif (key == "return" or key == "kpenter") and ac.touched then acceptAC(); return
    end
  end

  if key == "f5" and not isrepeat then
    if mods.shift then stopRun() elseif mods.ctrl then runOrRestart() else
      if run.running then runOrRestart() else startRun() end
    end
    return
  end
  if key == "f8" and not isrepeat then stepJump(mods.shift and -1 or 1); return end

  if mods.ctrl and not mods.alt then
    if key == "p" and not isrepeat then quickOpen(); return
    elseif key == "o" and not isrepeat then openFromProject(); return
    elseif key == "n" and mods.shift and not isrepeat then newProject(); return
    elseif key == "n" and not isrepeat then newFile(); return
    elseif key == "w" and not isrepeat then closeActive(); return
    elseif key == "e" and not isrepeat then jumpToClipboardError(); return
    elseif key == "h" and not isrepeat then openReplace(); return
    elseif key == "f" and mods.shift and not isrepeat then searchProject(); return
    elseif key == "`" and not isrepeat then togglePanel(); return
    elseif key == "b" and not isrepeat then toggleExplorer(); return
    elseif key == "s" and mods.shift and not isrepeat then saveAs(); return
    elseif key == "pageup" then cycle(-1); return
    elseif key == "pagedown" then cycle(1); return
    elseif key == "=" or key == "+" or key == "kp+" then zoom(1); return
    elseif key == "-" or key == "kp-" then zoom(-1); return
    elseif key == "0" or key == "kp0" then zoom(0); return
    end
  end
  local d = doc()
  if d then
    local v0 = d.buffer.version
    local handled = d.view:keypressed(key, mods)
    if handled and key == "backspace" and d.buffer.version ~= v0 then sfx.play("backspace") end
    if ac and not MODIFIER_KEY[key] then
      if handled and key == "backspace" then updateAC(false) else closeAC() end
    end
  end
end

function Code.textinput(t)
  if menu.open then return end            -- e.g. the character Alt+F types on some keyboards
  local d = doc()
  if not d then return end
  if d.view:textinput(t) then
    sfx.play("typing")
    if t:match("^[%w_%.:]$") then updateAC(false, t) else closeAC() end
  end
end

local function panelClick(x, y, button)
  local r = panelRects.body
  for id, tr in pairs(panelRects.tabs or {}) do
    if inRect(x, y, tr) then panel.tab = id; return true end
  end
  for _, b in ipairs(panelRects.buttons or {}) do
    if inRect(x, y, b.r) then
      if not b.disabled then
        if b.id == "run" then runOrRestart()
        elseif b.id == "stop" then stopRun()
        elseif b.id == "clear" then panelConsole():clear(); panel.sel[panel.tab] = nil; panel.scroll[panel.tab] = 0
        elseif b.id == "close" then panel.open = false; relayout() end
      end
      return true
    end
  end
  if inRect(x, y, r) then
    if button == 1 then
      local c = panelConsole()
      local i = panel.scroll[panel.tab] + math.floor((y - r[2]) / glue.host.lineHeight) + 1
      if c.lines[i] then
        panel.sel[panel.tab] = i
        jumpToEntry(c, i)
      end
    end
    return true
  end
  return false
end

function Code.mousepressed(x, y, button, presses)
  if button == 1 and menuRects.labels then
    for i, r in ipairs(menuRects.labels) do                  -- a menu label toggles its menu
      if inRect(x, y, r) then
        if menu.open and menu.which == i then menu.open = false else openMenu(i) end
        return
      end
    end
  end
  if menu.open then                       -- any other click: pick a row, or just dismiss
    local k, i = menuRowAt(x, y)
    if button == 1 and i and levelItems(k)[i].sub then runMenuItem(k, i); return end   -- opens a flyout: stay open
    menu.open = false
    if button == 1 and i then runMenuItem(k, i) end
    return
  end
  if ac then                               -- click a suggestion to take it; any other click closes the popup
    local r = ac.rect
    if r and button == 1 and inRect(x, y, r) then
      local rows = math.min(8, #ac.items)
      local first = math.max(1, math.min(ac.sel - rows + 1, #ac.items - rows + 1))
      local i = first + math.floor((y - r[2] - 2) / r[5])
      if ac.items[i] then ac.sel = i; acceptAC() end
      return
    end
    closeAC()
  end
  if explorer:mousepressed(x, y, button) then return end
  if panel.open and panelClick(x, y, button) then return end
  if y < rect[2] + tabH() then return end                    -- rest of the menu bar: nothing there
  if y < rect[2] + topH() then
    for _, r in ipairs(tabRects) do
      if x >= r.x and x < r.x + r.w then
        if button == 1 and inRect(x, y, r.xr) then closeDoc(r.doc, "click x again to discard"); return end
        ws.active = r.doc
        if button == 3 then closeActive() end
        return
      end
    end
    return
  end
  local d = doc()
  if d then d.view:mousepressed(x, y, button, presses, glue.mods()) end
end

function Code.mousemoved(x, y)
  hoverX, hoverY = x, y
  if menu.open then
    for i, r in ipairs(menuRects.labels or {}) do            -- sliding across the bar switches menus
      if inRect(x, y, r) and menu.which ~= i then openMenu(i); return end
    end
    local k, i = menuRowAt(x, y)
    if i and levelItems(k)[i].enabled then setLevelSel(k, i, true) end
    return
  end
  if explorer:mousemoved(x, y) then relayout(); return end      -- dragging the sidebar edge
  local d = doc()
  if d then d.view:mousemoved(x, y) end
end

function Code.mousereleased(x, y, button)
  if explorer:mousereleased() then return end
  local d = doc()
  if d then d.view:mousereleased(x, y, button) end
end

function Code.wheelmoved(dx, dy)
  if menu.open then return end
  local mx, my = love.mouse.getPosition()
  if explorer:contains(mx, my) then explorer:wheel(dy); return end
  if panel.open and panelRects.body and (my >= panelRects.body[2] - tabH()) then
    local c = panelConsole()
    local _, rows = panelH()
    local maxScroll = math.max(0, #c.lines - (rows or panel.rows))
    local sc = panel.scroll[panel.tab] - dy * 3
    sc = math.max(0, math.min(sc, maxScroll))
    panel.scroll[panel.tab] = sc
    panel.follow[panel.tab] = (sc >= maxScroll)             -- scrolled to the bottom: follow new output again
    return
  end
  local d = doc()
  if d then
    if ac then closeAC() end
    d.view:wheelmoved(dx, dy, glue.mods())
  end
end

-- a dropped file opens only when it lives in one of the projects
function Code.filedropped(file)
  local name, rel = glue.locate(file:getFilename())
  if not name or rel == "" then shell.toast("Only files inside your Monolith projects can be opened", 5, "error"); return end
  if shell.openProject(name) and openPath(rel) then shell.toast("Opened " .. name .. "/" .. rel, 2) end
end

-- exposed for other tools (e.g. "open this script from the map editor")
function Code.open(path) return openPath(path) end

---------------------------------------------------------------- pop-out windows --
-- The options file was changed in another window (shell.listen "settings"): read it again.
function Code.reloadOptions()
  if not ws then return end
  loadLook(true)
end

-- a file dropped on another window's UI: open it here if it is inside the open project
function Code.openDropped(path)
  if type(path) == "string" and glue.relPath(path) then openPath(path) end
end
Code.remote = { open = true, refreshExplorer = true, openDropped = true }
Code.window = { width = 1280, height = 800 }

-- Moves the tool to another window: open files with their cursor and scroll, unsaved text, the bottom panel, the
-- running game. Text is only included for files with unsaved changes (and untitled ones). Undo history stays behind.
function Code.snapshot()
  local s = { docs = {}, panel = { open = panel.open, tab = panel.tab }, explorer = explorer and explorer.open or false,
              lastFind = lastFind, lastSearch = lastSearch, console = {} }
  for _, d in ipairs(ws.docs) do
    local b = d.buffer
    local rec = { path = d.path or false, title = d.title or false, cl = b.cl, cc = b.cc, scrollY = d.view.scrollY,
                  active = (d == ws.active), modified = b:isModified() }
    if rec.modified or not d.path then rec.text = b:getText() end
    s.docs[#s.docs + 1] = rec
  end
  local first = math.max(1, #runC.lines - 199)
  for i = first, #runC.lines do
    local l = runC.lines[i]
    s.console[#s.console + 1] = { text = l.text, kind = l.kind, file = l.file or false, line = l.line or false }
  end
  if run.running and run.job then
    s.run = { log = run.job.log, pid = run.job.pid, offset = run.job.offset, root = run.job.root, stopping = run.stopping }
  end
  return s
end

function Code.restore(s)
  if type(s) ~= "table" then return end
  for i = #ws.docs, 1, -1 do ws:close(ws.docs[i], true) end
  local active
  for _, rec in ipairs(s.docs or {}) do
    local d
    if rec.path then d = ws:open(rec.path) else d = ws:newFile(""); d.title = rec.title or d.title end
    if d then
      local b = d.buffer
      if type(rec.text) == "string" and rec.text ~= b:getText() then
        b:setTextUndoable(rec.text)
        if rec.modified then b.savedGroup = -1 end          -- unsaved text arrives as unsaved text
      end
      b:setCursor(rec.cl or 1, rec.cc or 0)
      d.view.scrollY = rec.scrollY or 0
      if rec.active then active = d end
    end
  end
  if #ws.docs == 0 then ws:newFile(SCRATCH) end
  ws.active = active or ws.docs[#ws.docs]
  if type(s.panel) == "table" then panel.open, panel.tab = s.panel.open and true or false, s.panel.tab == "search" and "search" or "console" end
  if explorer and s.explorer ~= nil then explorer.open = s.explorer and true or false end
  lastFind, lastSearch = tostring(s.lastFind or ""), tostring(s.lastSearch or "")
  runC:clear()
  for _, l in ipairs(s.console or {}) do runC:add(l.text, l.kind, l.file or nil, l.line or nil) end
  if type(s.run) == "table" and s.run.log and s.run.pid then
    run.job = { log = s.run.log, pid = s.run.pid, offset = s.run.offset or 0, root = s.run.root }
    run.running, run.stopping, run.restart, run.announced, run.tail = true, s.run.stopping or 0, false, true, 0
  else
    run.job, run.running, run.stopping, run.restart = nil, false, 0, false
  end
  relayout()
end
-- the rows a top menu would show right now ("File", "Edit", "View", "Run", "Options"); nil for an unknown name
function Code.menuItems(name)
  for _, m in ipairs(MENUS) do if m.name == name then return m.items() end end
end
function Code.workspace() return ws end
-- also for tests / other tools: the run state and the two panel consoles
function Code.console() return runC end
function Code.searchResults() return searchC end
function Code.isRunning() return run.running end
function Code.run() runOrRestart() end

return Code
