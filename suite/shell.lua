-- suite/shell.lua
-- The Monolith app shell: owns the window, forwards every LÖVE callback to the active tool, draws
-- the tool bar / status bar / toasts / modal prompt, and keeps one broken tool from taking the
-- whole suite down.
--
-- TOOL CONTRACT  (a table; every field except id/title is optional)
--   id, title        "code", "Code"
--   fullscreen       true: the tool gets the whole window and the shell draws no bars
--   load(shell)      once at startup
--   enter(shell)     tool becomes active          leave()   tool stops being active
--   layout(x,y,w,h)  the area the tool owns (on enter and on every resize)
--   update(dt)       draw(x,y,w,h)
--   keypressed(key, scancode, isrepeat, mods)   keyreleased(key)   textinput(text)
--   mousepressed(x,y,button,presses)   mousereleased(x,y,button)   mousemoved(x,y,dx,dy)
--   gamepadpressed(joystick, button)   wheelmoved(dx,dy)   resize(w,h)   filedropped(file)
--   status() -> string   shown in the status bar
--   projectChanged(root, keep) another project was opened (Shell.openProject): drop anything cached from the
--                        old one. Unsaved work that belongs to no project yet (and `keep`) must survive.
--   blocksSwitch(keep) -> bool  unsaved work that belongs to the open project (default: dirty())
--   dirty()  -> bool     unsaved work: tool-bar marker, and the window asks before closing
--   fullscreenChanged(on) the window went fullscreen / windowed (the Monolith settings menu, or any tool): keep your own copy of that state in sync
--   POP-OUT WINDOWS (suite/popout.lua): any tool can leave the main window and live in its own window, on any monitor,
--   with NO extra code - a window only ever runs the tool it owns. Optional, for tools that want to carry their state:
--   snapshot() -> plain table, restore(table)   the tool's view state (open files, the map being edited ...), moved
--                        to the new window when it pops out and back when it docks. A tool WITHOUT snapshot() is refused a
--                        pop-out (with a toast) while it holds unsaved work, so nothing is ever lost.
--                        restore() may be called BEFORE enter() (a new tool window) - it must not need the tool to be active.
--   reloadOptions()      the options file was changed in another window: re-read it.
--   remote = { open = true }  methods another window may run here with shell.callTool(id, "open", arg) (plain-data args).
--   window = { width = 1100, height = 700 }   the size of its window on first pop-out.
--   projectChanged / reloadOptions / fullscreenChanged also reach a tool that lives in another window (keep any
--   cached data of the open project current); nothing else does (no update / draw / input / enter / leave).
-- Every call is wrapped: an error marks the tool as "faulted" (traceback shown in its panel,
-- retried when you switch back to it) instead of crashing the app.
--
-- SHELL API FOR TOOLS (besides toast / prompt / switch / back / openProject ...)
--   shell.unsaved(exceptId) -> { titles }   tools holding unsaved project work, in EVERY window (Build uses it)
--   shell.callTool(id, method, ...)         run a `remote` method of a tool in whichever window owns it (no return value
--                                           when it lives in another window)
--   shell.broadcast(name, data)             an event for every OTHER window (plain data)     shell.listen(name, fn(data, from))
--   shell.windowed(id) -> bool              is the tool in its own window right now?
--   shell.back()  leaves the tool; in a tool window it brings the tool back to the main window instead.
--
-- SHELL KEYS   Ctrl+Shift+O      open a project
--              Ctrl+,            Monolith settings (same as clicking MONOLITH, top right)
--              Alt+W             pop the active tool out into its own window / bring it back (also: the little window
--                                icon on each tool tab, middle-click a tab, or the Monolith settings menu).
--                                In a tool window: Alt+W (or the X, or closing the window) returns the tool.
--              Fullscreen has NO hotkey: F11 / F1..F12 / Alt+Enter all belong to the active tool (the UI
--              editor uses F11 for edit mode and F1 for its help). Toggle it in the Monolith settings menu.
--              Monolith starts fullscreen; `love . --windowed` opts out. Tool windows are never fullscreen at start.
-- STARTUP      blank: no project open. love . --project=<name> opens one of your projects.
--              Projects live in <Monolith folder>/my_projects/ (see suite/glue.lua); nothing else can be opened.
--              A tool window is the same program started with --md-child=<tool> (suite/popout.lua does that).

local glue = require("suite.glue")
local paths = require("suite.paths")
local Prompt = require("suite.prompt")
local sfx = require("suite.sfx")
local unpack = unpack or table.unpack

local Shell = {}
local tools, byId = {}, {}
local active, previous
local prompt
local toast = { text = "", left = 0, kind = "info" }
local quitArmed = 0
local closeBtn        -- { x, y, w, h } of the top-right close button, nil while no tool bar is shown
local monoBtn         -- { x, y, w, h } of the MONOLITH label (opens the settings menu), nil while no tool bar is shown
local settings = { open = false, hover = nil, rows = {}, shown = {}, panel = nil }   -- the Monolith settings dropdown
local call            -- defined below (fault isolation); used by Shell.setFullscreen
local popout          -- the pop-out bridge (suite/popout.lua); nil = pop-out windows are off (no socket library ...)
local forceQuit = false      -- a tool window: the main window is going away / never answered, nothing may hold the window open
local childBoot = nil        -- a tool window that has not heard from the main window yet: { since = seconds }
local awayBtns = {}          -- the placeholder's buttons (main window): { focus = rect, bring = rect }
local iconRects = {}         -- tool id -> rect of the window icon on its tab
local iconHover              -- tool id whose window icon the mouse is over (status bar tells what a click does)
local flagT = 0              -- seconds until the dirty / blocks flags are pushed to the other windows again
local hooked = false         -- glue.dismissHint wrapped once

Shell.theme = {
  bg = { 0.075, 0.08, 0.10, 1 },
  bar = { 0.105, 0.115, 0.145, 1 },
  barActive = { 0.19, 0.30, 0.52, 1 },
  text = { 0.88, 0.90, 0.95, 1 },
  dim = { 0.50, 0.54, 0.62, 1 },
  error = { 0.95, 0.40, 0.40, 1 },
  ok = { 0.45, 0.85, 0.55, 1 },
  -- prompt
  panel = { 0.13, 0.145, 0.19, 1 },
  panelText = { 0.90, 0.92, 0.97, 1 },
  accent = { 0.35, 0.55, 0.95, 1 },
  selected = { 0.22, 0.34, 0.60, 1 },
  caret = { 0.95, 0.97, 1, 1 },
}
local T = Shell.theme

local function barH() return glue.host.lineHeight + 8 end

local function isChild() return popout ~= nil and popout:isChild() end
local function away(tool) return popout ~= nil and tool ~= nil and popout:away(tool.id) end
-- the active tool owns the whole window (no bars)? Not while it is away in another window: the placeholder needs the bars.
local function fullActive() return active ~= nil and active.fullscreen == true and not away(active) end

------------------------------------------------------------------ registry --

function Shell.register(tool)
  assert(tool.id and tool.title, "tool needs id and title")
  tools[#tools + 1] = tool
  byId[tool.id] = tool
end

function Shell.tool(id) return byId[id] end
function Shell.promptOpen() return prompt ~= nil and not prompt.closed end
function Shell.active() return active end
function Shell.tools() return tools end
function Shell.popout() return popout end

function Shell.toast(text, secs, kind)
  toast.text, toast.left, toast.kind = text, secs or 2.5, kind or "info"
end

function Shell.prompt(opts)
  opts.clipboardGet = opts.clipboardGet or glue.host.clipboardGet
  prompt = Prompt.new(opts)
  return prompt
end

---------------------------------------------------------------- fullscreen --

-- Monolith is a fullscreen app: conf.lua asks for it and Shell.load() makes sure of it. This is the ONE
-- place that changes the window mode, so every tool (and the UI template's FULLSCREEN row) hears about it.
-- (A tool window is a normal window and stays one until its own settings menu says otherwise.)
local function windowApi() return love.window and love.window.setFullscreen and love.window end

function Shell.isFullscreen()
  local w = windowApi()
  return w ~= nil and w.getFullscreen ~= nil and w.getFullscreen() or false
end

function Shell.setFullscreen(on)
  local w = windowApi()
  if not w then return false end
  on = not not on
  if Shell.isFullscreen() ~= on then
    if not w.setFullscreen(on, "desktop") then return false end
  end
  for _, tool in ipairs(tools) do call(tool, "fullscreenChanged", on) end
  return true
end

function Shell.toggleFullscreen() return Shell.setFullscreen(not Shell.isFullscreen()) end

------------------------------------------------------------ fault isolation --

local function resetGraphics()
  local g = love.graphics
  pcall(g.origin)
  pcall(g.setScissor)
  pcall(g.setCanvas)
  pcall(g.setShader)
  pcall(g.setColor, 1, 1, 1, 1)
  if g.setDepthMode then pcall(g.setDepthMode, "always", false) end
end

-- call tool[name](...) with errors trapped. Returns ok, result
local function callRaw(tool, name, ...)
  local fn = tool[name]
  if not fn or tool.fault then return false end
  local args = { n = select("#", ...), ... }
  local ok, res = xpcall(function() return fn(unpack(args, 1, args.n)) end, debug.traceback)
  if ok then return true, res end
  tool.fault = tostring(res)
  print(("[monolith] tool '%s' faulted in %s():\n%s"):format(tool.id, name, tool.fault))
  resetGraphics()
  Shell.toast(("Tool '%s' crashed in %s() - see its panel"):format(tool.title, name), 6, "error")
  return false
end

-- A tool lives in ONE window. While another window owns it, this window never updates, draws or feeds input to
-- its copy (there must never be two live editors of the same thing) - except for the calls that keep the
-- cached data of the open project / the options current.
local PASS = { load = true, projectChanged = true, reloadOptions = true, fullscreenChanged = true, refreshFont = true }
function call(tool, name, ...)
  if popout and not PASS[name] and popout:away(tool.id) then return false end
  return callRaw(tool, name, ...)
end
Shell.call = call

-- unsaved work of a tool, wherever it lives (another window reports it through the shared store)
-- A tool that crashed (tool.fault) can no longer be asked, but whatever it held when it last answered is still
-- unsaved as far as anyone knows: report that instead of "clean", so a crash never lets the quit guard or a
-- project switch wave unsaved work through. The answer is remembered per tool and per question.
local lastAnswer = setmetatable({}, { __mode = "k" })
local function ask(tool, method, keep)
  local ok, d = call(tool, method, keep)
  local memo = lastAnswer[tool] or {}
  lastAnswer[tool] = memo
  if ok then memo[method] = (d and true or false); return memo[method] end
  if tool.fault then return memo[method] or false end
  return false
end

local function toolDirty(tool, method, keep)
  if popout and popout:away(tool.id) then return popout:isDirty(tool.id) end
  return ask(tool, method or "dirty", keep)
end

-- unsaved work that belongs to the open project (blocksSwitch), wherever the tool lives
local function toolBlocks(tool, keep)
  if popout and popout:away(tool.id) then return popout:isBlocking(tool.id) end
  return ask(tool, tool.blocksSwitch and "blocksSwitch" or "dirty", keep)
end

local function layout()
  if not active then return end
  call(active, "layout", Shell.contentRect())
end

-- the rectangle a tool owns right now
function Shell.contentRect()
  local w, h = love.graphics.getDimensions()
  if fullActive() then return 0, 0, w, h end
  local bh = barH()
  return 0, bh, w, math.max(0, h - 2 * bh)
end

------------------------------------------------------------------- project --

local function updateTitle()
  local t = "Monolith"
  if active then t = t .. " - " .. active.title .. (isChild() and " window" or "") end
  if glue.hasProject() then t = t .. " - " .. glue.projectName() end
  love.window.setTitle(t)
end

-- titles of the tools holding unsaved work (in any window)
local function unsavedTools()
  local dirty = {}
  for _, tool in ipairs(tools) do
    if toolDirty(tool) then dirty[#dirty + 1] = tool.title .. (away(tool) and " (own window)" or "") end
  end
  return dirty
end

-- titles of the tools holding unsaved work that belongs to the open project
local function blockers(keep)
  local out = {}
  for _, tool in ipairs(tools) do
    if toolBlocks(tool, keep) then out[#out + 1] = tool.title end
  end
  return out
end

-- for the Build tool: who has unsaved project work (everywhere), except `exceptId`
function Shell.unsaved(exceptId)
  local out = {}
  for _, tool in ipairs(tools) do
    if tool.id ~= exceptId and toolBlocks(tool) then out[#out + 1] = tool.title end
  end
  return out
end

-- Can project `name` be opened now? true, or false + the reason. `keep`: a document that is moving there.
function Shell.canOpenProject(name, keep)
  if name and name == glue.projectName() then return true end
  local dirty = blockers(keep)
  if #dirty > 0 then
    return false, ("Save or close unsaved work in %s first (%s)"):format(glue.projectName() or "this project", table.concat(dirty, ", "))
  end
  return true
end

-- Open the project called `name` and tell every tool (and every window). Returns true, or false + the reason
-- (also shown as a toast unless quiet).
function Shell.openProject(name, quiet, keep)
  local function fail(msg)
    if not quiet then Shell.toast(msg, 5, "error") end
    return false, msg
  end
  local found = glue.findProject(name)
  if not found then return fail("No project named " .. tostring(name)) end
  if found == glue.projectName() then return true end
  local ok, err = Shell.canOpenProject(found, keep)
  if not ok then return fail(err) end
  ok, err = glue.setProject(found)
  if not ok then return fail(err) end
  for _, tool in ipairs(tools) do call(tool, "projectChanged", glue.projectRoot(), keep) end
  updateTitle()
  if popout then popout:setProject(found) end       -- every other window follows (see followProject)
  if not quiet then Shell.toast("Project: " .. found, 3, "ok") end
  return true
end

-- another window opened a project: follow it. (Unsaved work that blocks a switch was already checked by that window.)
local function followProject(name)
  if childBoot then return end                      -- a starting tool window reads the project itself, in finishChildLoad
  if name == glue.projectName() then return end
  if name then
    local found = glue.findProject(name)
    if not found or not glue.setProject(found) then return end
  else
    glue.setProject(nil)
  end
  for _, tool in ipairs(tools) do call(tool, "projectChanged", glue.projectRoot()) end
  updateTitle()
  Shell.toast("Project: " .. tostring(glue.projectName() or "none"), 3, "ok")
end

-- a prompt that only accepts the name of an existing project
function Shell.pickProject(label, onPick)
  local projects = glue.listProjects()
  if #projects == 0 then Shell.toast("No projects yet - File > New Project makes one", 4, "error"); return end
  local p = Shell.prompt{
    label = label, items = projects,
    onSubmit = function(_, item)
      if not item then Shell.toast("Pick one of the listed projects", 3, "error"); return "keep" end
      onPick(item)
    end,
  }
  for i, e in ipairs(p.shown) do if e.item == glue.projectName() then p.sel = i end end
end

-- Ctrl+Shift+O
function Shell.openProjectPrompt()
  Shell.pickProject("Open project", function(name) Shell.openProject(name) end)
end

-- ask for a name, create the folder and open it. then(name) runs afterwards. `keep`: see openProject.
function Shell.newProjectPrompt(after, keep)
  local ok, why = Shell.canOpenProject(nil, keep)
  if not ok then Shell.toast(why, 5, "error"); return end
  Shell.prompt{
    label = "New project name",
    onSubmit = function(text)
      local name, err = glue.createProject(text)
      if not name then Shell.toast(err, 4, "error"); return "keep" end
      if not Shell.openProject(name, false, keep) then return end
      Shell.toast("Created project " .. name, 3, "ok")
      if after then after(name) end
    end,
  }
end

-- a dropped folder opens only when it IS one of the projects
function Shell.directorydropped(path)
  local name, rel = glue.locate(path)
  if name and rel == "" then Shell.openProject(name)
  else Shell.toast("Only folders inside your Monolith projects folder can be opened", 5, "error") end
end

------------------------------------------------------------------ switching --

function Shell.switch(id)
  local tool = byId[id]
  if not tool or tool == active then return false end
  if tool.popoutOnly and not isChild() then return false end
  if isChild() and id ~= popout:ownTool() then
    -- a tool window only ever shows its own tool: ask the main window to show the other one
    popout:requestSwitch(id)
    Shell.toast(("%s is shown in the main window"):format(tool.title), 2)
    return false
  end
  Shell.closeSettings()
  if active then
    call(active, "leave")
    active.fault = nil          -- faulted tools get a fresh start next time
    previous = active
  end
  active = tool
  tool.fault = nil
  updateTitle()
  layout()
  call(tool, "enter", Shell)
  Shell.toast(tool.title, 1.5)
  return true
end

function Shell.back()
  if isChild() then Shell.closeWindow(); return end        -- EXIT in a tool window = bring the tool back
  if previous then Shell.switch(previous.id) elseif tools[1] then Shell.switch(tools[1].id) end
end

------------------------------------------------------------ pop-out windows --

function Shell.windowed(id)
  local tool = byId[id]
  if not popout or not tool then return false end
  if isChild() then return id == popout:ownTool() end
  return popout:away(id)
end

local function titleOf(id) local t = byId[id]; return t and t.title or tostring(id) end

local function whyNot()
  if not popout then return "Pop-out windows are not available (the LuaSocket library could not be loaded)" end
  return popout.why or "Pop-out windows are not available here"
end

-- Open a tool in its own window (main window only). Returns true, or false + the reason (also toasted).
function Shell.popOut(id)
  local tool = byId[id]
  if not tool then return false, "unknown tool" end
  if not popout or isChild() or not popout.canPopOut then
    local why = isChild() and "Only the main window opens tool windows" or whyNot()
    Shell.toast(why, 5, "error")
    return false, why
  end
  local ok, why = popout:popOut(id)
  if not ok then Shell.toast(why or "Could not open the window", 5, "error"); return false, why end
  return true
end

-- Bring a tool's window back into the main window (main window only).
function Shell.dock(id)
  if not popout or isChild() then return false, "not in the main window" end
  local ok, why = popout:dock(id)
  if not ok then Shell.toast(why or "Could not dock the window", 5, "error"); return false, why end
  return true
end

function Shell.dockAll()
  if not popout or isChild() then return end
  popout:dockAll()
end

-- A tool window asks to close (X, Alt+W, EXIT): the tool goes back to the main window. See Shell.quit.
function Shell.closeWindow()
  if isChild() then love.event.quit() end
end

-- Alt+W / the tab icon / middle click / settings: pop the tool out, or bring it back.
function Shell.toggleWindow(id)
  id = id or (active and active.id)
  if not id or not byId[id] then return false end
  if isChild() then
    if id == popout:ownTool() then Shell.closeWindow(); return true end
    return false
  end
  if not popout or not popout.canPopOut then
    Shell.toast(whyNot(), 5, "error")
    return false
  end
  if popout:status(id) == "docked" then return (Shell.popOut(id)) end
  return (Shell.dock(id))
end

-- Run a tool method (one the tool lists in `remote`) in whichever window owns the tool.
function Shell.callTool(id, method, ...)
  local tool = byId[id]
  if not tool or type(method) ~= "string" or not (tool.remote and tool.remote[method]) then return false end
  if not away(tool) then return (call(tool, method, ...)) end
  if not popout then return false end
  return popout:callIn(id, method, { ... })
end

function Shell.broadcast(name, data) if popout then popout:broadcast(name, data) end end
function Shell.listen(name, fn)
  if popout then return popout:listen(name, fn) end
  return function() end
end

-- the main window: send the dirty / blocks flags of every tool this window owns, about 6 times a second
local function syncFlags(dt)
  if not popout or not popout.store or not popout:isReady() then return end
  flagT = flagT - dt
  if flagT > 0 then return end
  flagT = 0.15
  for _, tool in ipairs(tools) do
    if popout:owns(tool.id) then
      popout:setDirty(tool.id, toolDirty(tool))
      popout:setBlocks(tool.id, toolBlocks(tool))
    end
  end
end

-- The main window opened the other windows' tools: what to do with the tool when its window opens / closes.
local function onChanged(id, status)
  local tool = byId[id]
  if not tool then return end
  if status == "launching" then
    if tool == active then callRaw(tool, "leave") end          -- the snapshot was taken before this; the tool is idle now
    Shell.toast(("Opening %s in its own window..."):format(tool.title), 3)
  elseif status == "windowed" then
    sfx.play("popout")
    Shell.toast(("%s is in its own window"):format(tool.title), 2.5, "ok")
  elseif status == "docked" then
    sfx.play("popoutrehome")
    if tool == active then
      tool.fault = nil
      layout()
      callRaw(tool, "enter", Shell)
    end
    Shell.toast(("%s is back in the main window"):format(tool.title), 2.5, "ok")
  end
  updateTitle()
end

-- a tool window finished starting: the main window answered. Project first (the tools read files from it).
local function finishChildLoad(snap)
  if not childBoot then return end
  childBoot = nil
  local name = popout:projectName()
  glue.setProject(nil)
  if name then glue.setProject(name) end
  for _, tool in ipairs(tools) do call(tool, "load", Shell) end
  local own = byId[popout:ownTool()]
  if not own then
    print("[monolith] tool window: unknown tool '" .. tostring(popout:ownTool()) .. "'")
    forceQuit = true
    love.event.quit()
    return
  end
  if snap then call(own, "restore", snap) end                 -- before enter(): the tool shows the moved state at once
  Shell.switch(own.id)
end

local function remoteCall(id, method, args)
  local tool = byId[id]
  if not tool or not (tool.remote and tool.remote[method]) then return end
  call(tool, method, unpack(args, 1, #args))
end

local function startPopout(args)
  popout = nil
  local okRequire, Popout = pcall(require, "suite.popout")
  if not okRequire then print("[monolith] pop-out windows are off: " .. tostring(Popout)); return end
  -- the game arguments, plus LÖVE's global `arg` (a tool window is recognised by --md-child=<tool>)
  local merged = {}
  for _, a in ipairs(args or {}) do merged[#merged + 1] = a end
  local global = rawget(_G, "arg")
  if type(global) == "table" then for _, a in ipairs(global) do merged[#merged + 1] = a end end
  local okNew, obj = pcall(Popout.new, {
    args = merged, globalArgs = global,
    tools = function() return tools end,
    callbacks = {
      snapshot = function(id) local t = byId[id]; if t and t.snapshot then return t.snapshot() end end,
      restore = function(id, snap) local t = byId[id]; if t then call(t, "restore", snap) end end,
      canSnapshot = function(id) local t = byId[id]; return t ~= nil and t.snapshot ~= nil and t.restore ~= nil end,
      isDirty = function(id) local t = byId[id]; return t ~= nil and t.dirty ~= nil and t.dirty() and true or false end,
      changed = onChanged,
      notify = function(text, kind) Shell.toast(text, 5, kind == "error" and "error" or nil) end,
      requestQuit = function(forced)
        if forced then forceQuit = true end
        love.event.quit()
      end,
      ready = finishChildLoad,
      call = remoteCall,
      switch = function(id) Shell.switch(id) end,
      focus = function()
        local w = love.window
        if w and w.restore then pcall(w.restore) end
        if w and w.requestAttention then pcall(w.requestAttention, false) end
      end,
    },
  })
  if not okNew then print("[monolith] pop-out windows are off: " .. tostring(obj)); return end
  local okStart, started, err = pcall(obj.start, obj)
  if not okStart or not started then
    print("[monolith] pop-out bridge: " .. tostring(okStart and err or started))
    if obj:isChild() then popout = obj; forceQuit = true; love.event.quit() end   -- a tool window nobody answers
    return
  end
  popout = obj
  popout:onProject(followProject)
  -- options changed in another window (Code > Options): re-read them here
  popout:listen("settings", function()
    for _, tool in ipairs(tools) do call(tool, "reloadOptions") end
  end)
  -- "GOT IT" on a hint card in one window puts the hint away in every window
  popout:listen("hint", function(data)
    if type(data) == "table" and type(data.id) == "string" then glue.hintState(data.id).dismissed = true end
  end)
  if not hooked then
    hooked = true
    local original = glue.dismissHint
    glue.dismissHint = function(id)
      original(id)
      if popout then popout:broadcast("hint", { id = id }) end
    end
  end
end

------------------------------------------------------------ monolith settings --

-- The dropdown under the MONOLITH label. These are settings of the Monolith editor itself, NOT of the
-- Ultimate_UI template (that has its own settings pages). Rows are data: add one here and it shows up.
--   { label (string | function), value() -> string, toggle(), hidden() -> bool (optional), action = true (optional) }
-- A row marked `action` runs something instead of flipping a value; its menu closes afterwards.
local function windowsOpen()
  local n = 0
  if popout and not isChild() then for _, t in ipairs(tools) do if popout:away(t.id) then n = n + 1 end end end
  return n
end

Shell.settingsRows = {
  { label = "Fullscreen",
    value = function() return Shell.isFullscreen() and "ON" or "OFF" end,
    toggle = function() Shell.toggleFullscreen() end },
  { label = function()
      if isChild() then return "Bring this tool back" end
      return away(active) and "Bring back the active tool" or "Pop out the active tool"
    end,
    value = function() return (popout and (isChild() or popout.canPopOut)) and "Alt+W" or "unavailable" end,
    toggle = function() Shell.toggleWindow() end,
    action = true, hidden = function() return popout == nil end },
  { label = "Dock all windows",
    value = function() local n = windowsOpen(); return n > 0 and tostring(n) .. " open" or "none open" end,
    toggle = function() Shell.dockAll() end,
    action = true, hidden = function() return popout == nil or isChild() end },
  { label = "Reopen windows on start",
    value = function() return (popout and popout.autorestore) and "ON" or "OFF" end,
    toggle = function() if popout then popout:setAutorestore(not popout.autorestore) end end,
    hidden = function() return popout == nil or isChild() end },
  { label = "Updates",
    value = function() return away(byId["updater"]) and "open" or "666mayn/Monolith" end,
    toggle = function()
      if away(byId["updater"]) then popout:focus("updater") else Shell.popOut("updater") end
    end,
    action = true, hidden = function() return popout == nil or isChild() or byId["updater"] == nil end },
}

local function rowLabel(row) if type(row.label) == "function" then return row.label() end return row.label end

local function shownRows()
  local out = {}
  for _, row in ipairs(Shell.settingsRows) do
    if not (row.hidden and row.hidden()) then out[#out + 1] = row end
  end
  return out
end

local function flip(row)
  row.toggle()
  if row.action then Shell.closeSettings() end
end

function Shell.settingsOpen() return settings.open end
function Shell.openSettings() settings.open, settings.hover = true, nil end
function Shell.closeSettings() settings.open, settings.hover = false, nil end
function Shell.toggleSettings() if settings.open then Shell.closeSettings() else Shell.openSettings() end end

local function inRect(r, x, y) return r ~= nil and x >= r[1] and x < r[1] + r[3] and y >= r[2] and y < r[2] + r[4] end

-- which settings row is under (x, y)? nil when none
local function settingsRowAt(x, y)
  for i, r in ipairs(settings.rows) do if inRect(r, x, y) then return i end end
end

------------------------------------------------------------------- lifecycle --

function Shell.load(args)
  paths.install()
  glue.setFontSize(glue.DEFAULT_SIZE)
  love.graphics.setBackgroundColor(T.bg)

  -- pop-out windows: the bridge between this window and the others (nil = feature off, nothing else changes)
  startPopout(args)

  if isChild() then
    -- A tool window. It shows the tool of the main window's snapshot as soon as the main window answers
    -- (popout.lua calls finishChildLoad from update); until then there is nothing to show.
    childBoot = { since = 0 }
    love.window.setTitle("Monolith - " .. titleOf(popout:ownTool()) .. " window")
    return
  end

  -- fullscreen by default (conf.lua asks for it; this also covers a conf that was edited or overridden)
  local windowed = false
  for _, a in ipairs(args or {}) do if a == "--windowed" then windowed = true end end
  if not windowed and windowApi() and not Shell.isFullscreen() then Shell.setFullscreen(true) end

  -- Monolith starts blank. --project=<name> opens one of the projects.
  local wanted, wantedProject
  for _, a in ipairs(args or {}) do
    wanted = wanted or a:match("^%-%-tool=(.+)$")
    wantedProject = wantedProject or a:match("^%-%-project=(.+)$")
  end
  local startupNote
  glue.setProject(nil)
  if wantedProject then
    local ok, err = glue.setProject(wantedProject)
    if not ok then startupNote = "--project: " .. tostring(err); print("[monolith] " .. startupNote) end
  end
  if popout then popout:setProject(glue.projectName()) end

  -- the project must be known before the tools load: they read files from it
  for _, tool in ipairs(tools) do call(tool, "load", Shell) end
  Shell.switch((wanted and byId[wanted] and wanted) or (tools[1] and tools[1].id))
  if startupNote then Shell.toast(startupNote, 6, "error")
  elseif glue.hasProject() then Shell.toast("Project: " .. glue.projectName(), 3.5)
  else Shell.toast("File > New Project to start, or Ctrl+O to open one", 4) end

  -- windows that were open when Monolith last closed (Monolith settings > Reopen windows on start)
  if popout then popout:restoreWindows() end
end

-- what must keep running even when no tool does: toast / quit timers and the bridge to the other windows
local function shellTick(dt)
  if toast.left > 0 then toast.left = toast.left - dt end
  if quitArmed > 0 then quitArmed = quitArmed - dt end
  if popout then
    local ok, err = pcall(popout.poll, popout, dt)
    if not ok then
      print("[monolith] pop-out bridge failed, windows are off: " .. tostring(err))
      if isChild() then forceQuit = true; love.event.quit() end
    end
  end
end

function Shell.update(dt)
  shellTick(dt)
  if childBoot then childBoot.since = childBoot.since + dt; return end
  syncFlags(dt)
  if active then call(active, "update", dt) end
end

-- A frame while the window is being resized (suite/resizefreeze.lua): tools are frozen, only the shell ticks.
function Shell.updateFrozen(dt) shellTick(dt) end

function Shell.resize(w, h)
  layout()
  if active then call(active, "resize", w, h) end
end

-- A tool window is closing (X, Alt+W, EXIT, or the main window asked): the tool's state goes back to the main window.
-- Returns true to keep the window open (unsaved work that cannot travel: close again to discard it).
local function quitChild()
  if forceQuit then popout:finishChild(nil); return false end           -- the main window is gone: nothing to hand back
  local own = byId[popout:ownTool()]
  if not own or childBoot then popout:finishChild(nil); return false end
  local snap, why = popout:takeSnapshot(own.id)
  if snap == false then
    -- unsaved work that has no way to reach the main window
    if popout.closeAsked then
      -- The main window asked for the tool back ("Bring back", Dock all windows). Never discard work on someone
      -- else's say-so: stay open and tell the main window, which stops waiting for this window to leave.
      popout:refuseClose(why)
      Shell.toast(why .. " - the main window asked for this tool back", 6, "error")
      return true
    end
    if quitArmed > 0 then popout:finishChild(nil); return false end
    quitArmed = 4
    Shell.toast(why .. " - close again to discard it", 5, "error")
    return true
  end
  callRaw(own, "leave")
  popout:finishChild(snap or nil)
  return false
end

function Shell.quit()
  if isChild() then return quitChild() end
  local dirty = unsavedTools()
  if #dirty == 0 or quitArmed > 0 then
    if popout then popout:quit() end                  -- remember the open windows, close them, close the bridge
    return false
  end
  quitArmed = 4
  Shell.toast("Unsaved changes in: " .. table.concat(dirty, ", ") .. " - close again to discard", 4, "error")
  return true
end

------------------------------------------------------------------------ draw --

local function drawFault(d, tool, x, y, w, h)
  d.rect(x, y, w, h, T.bg)
  d.text(("Tool '%s' crashed"):format(tool.title), x + 16, y + 12, T.error)
  d.text("Switch to another tool and back to retry. Traceback (also in the console):", x + 16, y + 12 + glue.host.lineHeight * 1.5, T.dim)
  love.graphics.setFont(glue.font)
  love.graphics.setColor(T.text)
  love.graphics.printf(tool.fault, x + 16, y + 12 + glue.host.lineHeight * 3, w - 32)
end

local function overClose(x, y)
  local r = closeBtn
  return r ~= nil and x >= r[1] and x < r[1] + r[3] and y >= r[2] and y < r[2] + r[4]
end

-- a little "window leaving the window": filled while the tool is in its own window
local ICON = 14
local function drawWindowIcon(d, x, y, on, col)
  d.frame(x, y + 4, 10, 9, col, 1)
  d.rect(x + 5, y, 9, 8, on and col or T.bar)
  d.frame(x + 5, y, 9, 8, col, 1)
end

local function tabLabel(i, tool) return ("%d %s%s"):format(i, tool.title, toolDirty(tool) and "*" or "") end

local function drawBars(d, w, h)
  local bh, host = barH(), glue.host
  local mx, my = love.mouse.getPosition()
  d.rect(0, 0, w, bh, T.bar)
  local x = 8
  iconRects, iconHover = {}, nil
  local child = isChild()
  local canIcon = popout ~= nil and (child or popout.canPopOut)
  local tabIdx = 0
  for _, tool in ipairs(tools) do
    local mine = child and tool.id == popout:ownTool()
    if tool.popoutOnly and not mine then
      tool.tabX, tool.tabW = nil, nil
    else
      tabIdx = tabIdx + 1
      local label = tabLabel(tabIdx, tool)
      local showIcon = canIcon and (not child or tool.id == popout:ownTool())
      local tw = glue.textWidth(label) + 20 + (showIcon and (ICON + 6) or 0)
      local isAway = away(tool)
      if tool == active then d.rect(x, 4, tw, bh - 4, T.barActive) end
      local textCol = tool == active and T.text or T.dim
      d.text(label, x + 10, 4 + (bh - 4 - host.lineHeight) / 2, textCol)
      if showIcon then
        local r = { x + tw - ICON - 6, 4 + math.floor((bh - 4 - ICON) / 2), ICON, ICON }
        iconRects[tool.id] = r
        local hot = inRect(r, mx, my)
        if hot then
          d.rect(r[1] - 3, r[2] - 3, ICON + 6, ICON + 6, T.selected)
          iconHover = tool.id
        end
        drawWindowIcon(d, r[1], r[2], isAway or mine, (hot or isAway or mine) and T.caret or textCol)
      end
      tool.tabX, tool.tabW = x, tw
      x = x + tw + 4
    end
  end
  -- close button in the very corner, MONOLITH to its left
  local cw = math.floor(bh * 1.5)
  closeBtn = { w - cw, 0, cw, bh }
  local hover = overClose(mx, my)
  if hover then d.rect(w - cw, 0, cw, bh, T.error) end
  d.text("X", w - cw + math.floor((cw - glue.textWidth("X")) / 2), (bh - host.lineHeight) / 2, hover and T.caret or T.text)
  -- MONOLITH is a button: it opens the Monolith settings dropdown
  -- (this label alone is drawn in the "brand" font slot: Bold Pixels, whatever the Suite Font is)
  local label = "MONOLITH  v"
  local prevFont = glue.useFont("brand")
  local lw = glue.textWidth(label) + 16
  local blh = glue.host.lineHeight
  monoBtn = { w - cw - lw - 2, 0, lw, bh }
  local mhover = inRect(monoBtn, mx, my)
  if settings.open then d.rect(monoBtn[1], monoBtn[2], monoBtn[3], monoBtn[4], T.barActive)
  elseif mhover then d.rect(monoBtn[1], monoBtn[2], monoBtn[3], monoBtn[4], T.panel) end
  d.text(label, monoBtn[1] + 8, (bh - blh) / 2, (settings.open or mhover) and T.text or T.dim)
  glue.useFont(prevFont)

  d.rect(0, h - bh, w, bh, T.bar)
  d.clip(0, h - bh, w, bh)
  local ok, s = false, nil
  if iconHover then
    local id = iconHover
    if child then s, ok = "Bring " .. titleOf(id) .. " back to the main window  (Alt+W)", true
    elseif away(byId[id]) then s, ok = "Bring " .. titleOf(id) .. " back from its window  (Alt+W)", true
    else s, ok = "Open " .. titleOf(id) .. " in its own window  (Alt+W)", true end
  elseif active and active.status then ok, s = call(active, "status") end
  if not ok and active and away(active) then
    ok, s = true, titleOf(active.id) .. " is in its own window"
  end
  d.text(ok and s or "", 10, h - bh + (bh - host.lineHeight) / 2, T.dim)
  d.unclip()
end

local function button(d, r, label, hot)
  d.rect(r[1] - 1, r[2] - 1, r[3] + 2, r[4] + 2, T.accent)
  d.rect(r[1], r[2], r[3], r[4], hot and T.selected or T.panel)
  d.text(label, r[1] + math.floor((r[3] - glue.textWidth(label)) / 2), r[2] + math.floor((r[4] - glue.host.lineHeight) / 2), T.panelText)
end

-- what the main window shows instead of a tool that lives in its own window
local function drawAway(d, tool, x, y, w, h)
  d.rect(x, y, w, h, T.bg)
  local st = popout:status(tool.id)
  local lh = glue.host.lineHeight
  local msg
  if st == "launching" then msg = ("Opening %s in its own window..."):format(tool.title)
  elseif st == "docking" then msg = ("Bringing %s back..."):format(tool.title)
  else msg = ("%s is in its own window"):format(tool.title) end
  local cy = y + math.floor(h / 2) - lh * 3
  d.text(msg, x + math.floor((w - glue.textWidth(msg)) / 2), cy, T.text)
  local sub = "Alt+W brings it back"
  d.text(sub, x + math.floor((w - glue.textWidth(sub)) / 2), cy + math.floor(lh * 1.6), T.dim)
  local bw, bhh = glue.textWidth("Bring back") + 32, lh + 14
  local by = cy + lh * 4
  local mx, my = love.mouse.getPosition()
  awayBtns = {}
  if st == "launching" then
    awayBtns.bring = { x + math.floor((w - bw) / 2), by, bw, bhh }
    button(d, awayBtns.bring, "Cancel", inRect(awayBtns.bring, mx, my))
  else
    local gap = 16
    local fw = glue.textWidth("Show window") + 32
    local total = bw + gap + fw
    awayBtns.focus = { x + math.floor((w - total) / 2), by, fw, bhh }
    awayBtns.bring = { awayBtns.focus[1] + fw + gap, by, bw, bhh }
    button(d, awayBtns.focus, "Show window", inRect(awayBtns.focus, mx, my))
    button(d, awayBtns.bring, "Bring back", inRect(awayBtns.bring, mx, my))
  end
end

local function drawSettings(d, w, h)
  if not settings.open then return end
  local lh = glue.host.lineHeight
  local pad, rowH = 12, lh + 10
  local title, note = "MONOLITH SETTINGS", "Editor settings - not Ultimate_UI settings"
  local pw = math.max(glue.textWidth(title), glue.textWidth(note)) + pad * 2
  local rows = shownRows()
  settings.shown = rows
  for _, row in ipairs(rows) do
    pw = math.max(pw, glue.textWidth(rowLabel(row)) + glue.textWidth(row.value()) + 70)
  end
  local ph = pad + lh + 4 + lh + 10 + #rows * rowH + pad - 4
  local px = w - pw - 6
  local py = fullActive() and 6 or barH() + 2
  settings.panel = { px, py, pw, ph }
  d.rect(px - 1, py - 1, pw + 2, ph + 2, T.accent)
  d.rect(px, py, pw, ph, T.panel)
  d.text(title, px + pad, py + pad, T.accent)
  d.text(note, px + pad, py + pad + lh + 4, T.dim)
  settings.rows = {}
  local ry = py + pad + lh + 4 + lh + 10
  for i, row in ipairs(rows) do
    local r = { px + 4, ry, pw - 8, rowH }
    settings.rows[i] = r
    if settings.hover == i then d.rect(r[1], r[2], r[3], r[4], T.selected) end
    local v = row.value()
    d.text(rowLabel(row), px + pad, ry + 5, T.panelText)
    d.text(v, px + pw - pad - glue.textWidth(v), ry + 5, v == "ON" and T.ok or T.dim)
    ry = ry + rowH
  end
end

function Shell.draw()
  local w, h = love.graphics.getDimensions()
  local d = glue.draw
  love.graphics.clear(T.bg[1], T.bg[2], T.bg[3], 1, true, true)   -- colour + stencil + depth
  love.graphics.setColor(1, 1, 1, 1)

  if childBoot then
    local msg = "Connecting to the main Monolith window..."
    d.text(msg, math.floor((w - glue.textWidth(msg)) / 2), math.floor(h / 2), T.dim)
    return
  end

  local x, y, cw, ch = Shell.contentRect()
  awayBtns = {}
  if active then
    if fullActive() then
      closeBtn = nil
      glue.setBaseClip(nil)
    else
      drawBars(d, w, h)
      glue.setBaseClip(x, y, cw, ch)
    end
    if away(active) then drawAway(d, active, x, y, cw, ch)
    elseif active.fault then drawFault(d, active, x, y, cw, ch)
    else call(active, "draw", x, y, cw, ch) end
    glue.setBaseClip(nil)
  end

  drawSettings(d, w, h)

  if prompt and not prompt.closed then
    prompt:draw(d, glue.host, 0, fullActive() and 20 or barH() + 10, w, T)
  end

  if toast.left > 0 and toast.text ~= "" then
    local tw = glue.textWidth(toast.text) + 24
    local ty = h - barH() * 2 - 6
    local col = toast.kind == "error" and T.error or (toast.kind == "ok" and T.ok or T.accent)
    if fullActive() then ty = h - barH() - 6 end
    d.rect((w - tw) / 2 - 1, ty - 1, tw + 2, glue.host.lineHeight + 10, col)
    d.rect((w - tw) / 2, ty, tw, glue.host.lineHeight + 8, T.panel)
    d.text(toast.text, (w - tw) / 2 + 12, ty + 4, T.panelText)
  end
end

------------------------------------------------------------------------ input --

-- typing sounds belong to the Code and Map tools only (the UI tool has its own sounds)
local function sfxTool() return active and (active.id == "code" or active.id == "map") end

local function pruneprompt() if prompt and prompt.closed then prompt = nil end end

function Shell.keypressed(key, sc, isrepeat)
  if childBoot then return end
  local mods = glue.mods()
  if prompt then
    if key == "backspace" and sfxTool() then sfx.play("backspace") end
    prompt:keypressed(key, mods)
    pruneprompt()
    return
  end
  -- NO fullscreen hotkey: F11, F1..F12 and Alt+Enter are never taken here, they belong to the tool
  -- (the UI editor's F11 = edit mode, F1 = help). Fullscreen lives in the Monolith settings menu.
  if settings.open then
    -- the dropdown is modal-lite: Esc / Ctrl+, close it, Enter / Space flip the highlighted row (or the first)
    if key == "escape" or (mods.ctrl and key == ",") then Shell.closeSettings(); return end
    if (key == "return" or key == "kpenter" or key == "space") and not isrepeat then
      local row = (settings.shown[settings.hover or 1])
      if row then flip(row) end
    end
    return
  end
  if mods.ctrl and not mods.alt and key == "," and not isrepeat then
    Shell.openSettings()
    return
  end
  if mods.ctrl and mods.shift and not mods.alt and key == "o" and not isrepeat then
    Shell.openProjectPrompt()
    return
  end
  if mods.alt and not mods.ctrl and not isrepeat then
    if key == "w" then Shell.toggleWindow(); return end        -- pop the active tool out / bring it back
  end
  if active then call(active, "keypressed", key, sc, isrepeat, mods) end
end

function Shell.keyreleased(key, sc)
  if active and not prompt then call(active, "keyreleased", key, sc) end
end

function Shell.textinput(t)
  if childBoot then return end
  if prompt then
    if sfxTool() and t and t ~= "" and not t:find("%c") then sfx.play("typing") end
    prompt:textinput(t); return
  end
  if settings.open then return end
  if active then call(active, "textinput", t) end
end

local function inContent(x, y)
  local cx, cy, cw, ch = Shell.contentRect()
  return x >= cx and x < cx + cw and y >= cy and y < cy + ch
end

function Shell.mousepressed(x, y, button, presses)
  if childBoot then return end
  -- works even while a prompt is open. love.event.quit() goes through Shell.quit(), so unsaved work still warns
  if button == 1 and overClose(x, y) then love.event.quit(); return end
  if prompt then
    prompt:mousepressed(x, y, button, glue.mods())
    pruneprompt()
    return
  end
  if button == 1 and inRect(monoBtn, x, y) and not fullActive() then Shell.toggleSettings(); return end
  if settings.open then
    local i = button == 1 and settingsRowAt(x, y)
    if i then
      flip(settings.shown[i])
    elseif not inRect(settings.panel, x, y) then
      Shell.closeSettings()         -- a click anywhere else just closes the menu (and is not passed on)
    end
    return
  end
  if active and not fullActive() and y < barH() then
    if button == 1 then
      for _, tool in ipairs(tools) do
        local r = iconRects[tool.id]
        if r and inRect({ r[1] - 3, r[2] - 3, r[3] + 6, r[4] + 6 }, x, y) then Shell.toggleWindow(tool.id); return end
      end
    end
    if button == 1 or button == 3 then
      for _, tool in ipairs(tools) do
        if tool.tabX and x >= tool.tabX and x < tool.tabX + tool.tabW then
          if button == 3 then Shell.toggleWindow(tool.id)        -- middle click: pop out / bring back
          else Shell.switch(tool.id) end
          return
        end
      end
    end
    return
  end
  -- the placeholder of a tool that lives in another window
  if active and away(active) and button == 1 and inContent(x, y) then
    if inRect(awayBtns.bring, x, y) then Shell.dock(active.id)
    elseif inRect(awayBtns.focus, x, y) then popout:focus(active.id) end
    return
  end
  if active and inContent(x, y) then call(active, "mousepressed", x, y, button, presses or 1) end
end

-- moves and releases always reach the active tool so drags that leave the content area still end
function Shell.mousereleased(x, y, button)
  if active and not prompt and not settings.open then call(active, "mousereleased", x, y, button) end
end

function Shell.mousemoved(x, y, dx, dy)
  if prompt then prompt:mousemoved(x, y); return end
  if settings.open then settings.hover = settingsRowAt(x, y); return end
  if active then call(active, "mousemoved", x, y, dx, dy) end
end

function Shell.wheelmoved(dx, dy)
  if prompt then prompt:wheelmoved(dy); return end
  if settings.open or not active then return end
  local x, y = love.mouse.getPosition()
  if fullActive() or inContent(x, y) then call(active, "wheelmoved", dx, dy) end
end

-- a real controller reaches the active tool (the UI editor's menus take it)
function Shell.gamepadpressed(joystick, button)
  if prompt or settings.open then return end
  if active then call(active, "gamepadpressed", joystick, button) end
end

-- dropped files go to the active tool if it takes them, otherwise to the Code tool
function Shell.filedropped(file)
  if file == nil then return end
  if active and active.filedropped and not away(active) then call(active, "filedropped", file); return end
  local code = byId.code
  if not code then return end
  if away(code) then
    -- the Code tool lives in another window (or this is a tool window): the other window opens it by path
    if popout and code.remote and code.remote.open then
      local name = file:getFilename()
      if name and name ~= "" then popout:callIn("code", "openDropped", { name }) end
    end
    return
  end
  Shell.switch("code")
  call(code, "filedropped", file)
end

return Shell
