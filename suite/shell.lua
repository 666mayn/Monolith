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
-- Every call is wrapped: an error marks the tool as "faulted" (traceback shown in its panel,
-- retried when you switch back to it) instead of crashing the app.
--
-- SHELL KEYS   Alt+1..9  switch tool      Ctrl+Shift+O  open a project
--              Ctrl+,            Monolith settings (same as clicking MONOLITH, top right)
--              Fullscreen has NO hotkey: F11 / F1..F12 / Alt+Enter all belong to the active tool (the UI
--              editor uses F11 for edit mode and F1 for its help). Toggle it in the Monolith settings menu.
--              Monolith starts fullscreen; `love . --windowed` opts out.
-- STARTUP      blank: no project open. love . --project=<name> opens one of your projects.
--              Projects live in <Monolith folder>/my_projects/ (see suite/glue.lua); nothing else can be opened.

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
local settings = { open = false, hover = nil, rows = {}, panel = nil }   -- the Monolith settings dropdown
local call            -- defined below (fault isolation); used by Shell.setFullscreen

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

------------------------------------------------------------ monolith settings --

-- The dropdown under the MONOLITH label. These are settings of the Monolith editor itself, NOT of the
-- Ultimate_UI template (that has its own settings pages). Rows are data: add one here and it shows up.
--   { label, value() -> string, toggle() }
Shell.settingsRows = {
  { label = "Fullscreen",
    value = function() return Shell.isFullscreen() and "ON" or "OFF" end,
    toggle = function() Shell.toggleFullscreen() end },
}

function Shell.settingsOpen() return settings.open end
function Shell.openSettings() settings.open, settings.hover = true, nil end
function Shell.closeSettings() settings.open, settings.hover = false, nil end
function Shell.toggleSettings() if settings.open then Shell.closeSettings() else Shell.openSettings() end end

local function inRect(r, x, y) return r ~= nil and x >= r[1] and x < r[1] + r[3] and y >= r[2] and y < r[2] + r[4] end

-- which settings row is under (x, y)? nil when none
local function settingsRowAt(x, y)
  for i, r in ipairs(settings.rows) do if inRect(r, x, y) then return i end end
end

-- the rectangle a tool owns right now
function Shell.contentRect()
  local w, h = love.graphics.getDimensions()
  if active and active.fullscreen then return 0, 0, w, h end
  local bh = barH()
  return 0, bh, w, math.max(0, h - 2 * bh)
end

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
function call(tool, name, ...)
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
Shell.call = call

local function layout()
  if not active then return end
  call(active, "layout", Shell.contentRect())
end

------------------------------------------------------------------- project --

local function updateTitle()
  local t = "Monolith"
  if active then t = t .. " - " .. active.title end
  if glue.hasProject() then t = t .. " - " .. glue.projectName() end
  love.window.setTitle(t)
end

local function unsavedTools()
  local dirty = {}
  for _, tool in ipairs(tools) do
    local ok, d = call(tool, "dirty")
    if ok and d then dirty[#dirty + 1] = tool.title end
  end
  return dirty
end

-- titles of the tools holding unsaved work that belongs to the open project
local function blockers(keep)
  local out = {}
  for _, tool in ipairs(tools) do
    local ok, d = call(tool, tool.blocksSwitch and "blocksSwitch" or "dirty", keep)
    if ok and d then out[#out + 1] = tool.title end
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

-- Open the project called `name` and tell every tool. Returns true, or false + the reason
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
  if not quiet then Shell.toast("Project: " .. found, 3, "ok") end
  return true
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
  Shell.toast(("%s   (Alt+1..%d switches tool)"):format(tool.title, #tools), 2)
  return true
end

function Shell.back()
  if previous then Shell.switch(previous.id) elseif tools[1] then Shell.switch(tools[1].id) end
end

------------------------------------------------------------------- lifecycle --

function Shell.load(args)
  paths.install()
  glue.setFontSize(glue.DEFAULT_SIZE)
  love.graphics.setBackgroundColor(T.bg)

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

  -- the project must be known before the tools load: they read files from it
  for _, tool in ipairs(tools) do call(tool, "load", Shell) end
  Shell.switch((wanted and byId[wanted] and wanted) or (tools[1] and tools[1].id))
  if startupNote then Shell.toast(startupNote, 6, "error")
  elseif glue.hasProject() then Shell.toast("Project: " .. glue.projectName(), 3.5)
  else Shell.toast("File > New Project to start, or Ctrl+O to open one", 4) end
end

function Shell.update(dt)
  if toast.left > 0 then toast.left = toast.left - dt end
  if quitArmed > 0 then quitArmed = quitArmed - dt end
  if active then call(active, "update", dt) end
end

function Shell.resize(w, h)
  layout()
  if active then call(active, "resize", w, h) end
end

function Shell.quit()
  local dirty = {}
  for _, tool in ipairs(tools) do
    local ok, d = call(tool, "dirty")
    if ok and d then dirty[#dirty + 1] = tool.title end
  end
  if #dirty == 0 or quitArmed > 0 then return false end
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

local function drawBars(d, w, h)
  local bh, host = barH(), glue.host
  d.rect(0, 0, w, bh, T.bar)
  local x = 8
  for i, tool in ipairs(tools) do
    local label = ("%d %s%s"):format(i, tool.title, (tool.dirty and select(2, call(tool, "dirty"))) and "*" or "")
    local tw = glue.textWidth(label) + 20
    if tool == active then d.rect(x, 4, tw, bh - 4, T.barActive) end
    d.text(label, x + 10, 4 + (bh - 4 - host.lineHeight) / 2, tool == active and T.text or T.dim)
    tool.tabX, tool.tabW = x, tw
    x = x + tw + 4
  end
  -- close button in the very corner, MONOLITH to its left
  local cw = math.floor(bh * 1.5)
  closeBtn = { w - cw, 0, cw, bh }
  local hover = overClose(love.mouse.getPosition())
  if hover then d.rect(w - cw, 0, cw, bh, T.error) end
  d.text("X", w - cw + math.floor((cw - glue.textWidth("X")) / 2), (bh - host.lineHeight) / 2, hover and T.caret or T.text)
  -- MONOLITH is a button: it opens the Monolith settings dropdown
  -- (this label alone is drawn in the "brand" font slot: Bold Pixels, whatever the Suite Font is)
  local label = "MONOLITH  v"
  local prevFont = glue.useFont("brand")
  local lw = glue.textWidth(label) + 16
  local blh = glue.host.lineHeight
  monoBtn = { w - cw - lw - 2, 0, lw, bh }
  local mhover = inRect(monoBtn, love.mouse.getPosition())
  if settings.open then d.rect(monoBtn[1], monoBtn[2], monoBtn[3], monoBtn[4], T.barActive)
  elseif mhover then d.rect(monoBtn[1], monoBtn[2], monoBtn[3], monoBtn[4], T.panel) end
  d.text(label, monoBtn[1] + 8, (bh - blh) / 2, (settings.open or mhover) and T.text or T.dim)
  glue.useFont(prevFont)

  d.rect(0, h - bh, w, bh, T.bar)
  d.clip(0, h - bh, w, bh)
  local ok, s = false, nil
  if active and active.status then ok, s = call(active, "status") end
  d.text(ok and s or "", 10, h - bh + (bh - host.lineHeight) / 2, T.dim)
  d.unclip()
end

local function drawSettings(d, w, h)
  if not settings.open then return end
  local lh = glue.host.lineHeight
  local pad, rowH = 12, lh + 10
  local title, note = "MONOLITH SETTINGS", "Editor settings - not Ultimate_UI settings"
  local pw = math.max(glue.textWidth(title), glue.textWidth(note)) + pad * 2
  for _, row in ipairs(Shell.settingsRows) do
    pw = math.max(pw, glue.textWidth(row.label) + glue.textWidth("OFF") + 70)
  end
  local ph = pad + lh + 4 + lh + 10 + #Shell.settingsRows * rowH + pad - 4
  local px = w - pw - 6
  local py = (active and active.fullscreen) and 6 or barH() + 2
  settings.panel = { px, py, pw, ph }
  d.rect(px - 1, py - 1, pw + 2, ph + 2, T.accent)
  d.rect(px, py, pw, ph, T.panel)
  d.text(title, px + pad, py + pad, T.accent)
  d.text(note, px + pad, py + pad + lh + 4, T.dim)
  settings.rows = {}
  local ry = py + pad + lh + 4 + lh + 10
  for i, row in ipairs(Shell.settingsRows) do
    local r = { px + 4, ry, pw - 8, rowH }
    settings.rows[i] = r
    if settings.hover == i then d.rect(r[1], r[2], r[3], r[4], T.selected) end
    local v = row.value()
    d.text(row.label, px + pad, ry + 5, T.panelText)
    d.text(v, px + pw - pad - glue.textWidth(v), ry + 5, v == "ON" and T.ok or T.dim)
    ry = ry + rowH
  end
end

function Shell.draw()
  local w, h = love.graphics.getDimensions()
  local d = glue.draw
  love.graphics.clear(T.bg[1], T.bg[2], T.bg[3], 1, true, true)   -- colour + stencil + depth
  love.graphics.setColor(1, 1, 1, 1)

  local x, y, cw, ch = Shell.contentRect()
  if active then
    if active.fullscreen then
      closeBtn = nil
      glue.setBaseClip(nil)
    else
      drawBars(d, w, h)
      glue.setBaseClip(x, y, cw, ch)
    end
    if active.fault then drawFault(d, active, x, y, cw, ch)
    else call(active, "draw", x, y, cw, ch) end
    glue.setBaseClip(nil)
  end

  drawSettings(d, w, h)

  if prompt and not prompt.closed then
    prompt:draw(d, glue.host, 0, active and active.fullscreen and 20 or barH() + 10, w, T)
  end

  if toast.left > 0 and toast.text ~= "" then
    local tw = glue.textWidth(toast.text) + 24
    local ty = h - barH() * 2 - 6
    local col = toast.kind == "error" and T.error or (toast.kind == "ok" and T.ok or T.accent)
    if active and active.fullscreen then ty = h - barH() - 6 end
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
      local row = Shell.settingsRows[settings.hover or 1]
      if row then row.toggle() end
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
    local n = tonumber(key:match("^%d$")) or tonumber(key:match("^kp(%d)$"))
    if n and tools[n] then Shell.switch(tools[n].id); return end
  end
  if active then call(active, "keypressed", key, sc, isrepeat, mods) end
end

function Shell.keyreleased(key, sc)
  if active and not prompt then call(active, "keyreleased", key, sc) end
end

function Shell.textinput(t)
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
  -- works even while a prompt is open. love.event.quit() goes through Shell.quit(), so unsaved work still warns
  if button == 1 and overClose(x, y) then love.event.quit(); return end
  if prompt then
    prompt:mousepressed(x, y, button, glue.mods())
    pruneprompt()
    return
  end
  if button == 1 and inRect(monoBtn, x, y) and not (active and active.fullscreen) then Shell.toggleSettings(); return end
  if settings.open then
    local i = button == 1 and settingsRowAt(x, y)
    if i then
      Shell.settingsRows[i].toggle()
    elseif not inRect(settings.panel, x, y) then
      Shell.closeSettings()         -- a click anywhere else just closes the menu (and is not passed on)
    end
    return
  end
  if active and not active.fullscreen and y < barH() then
    if button == 1 then
      for _, tool in ipairs(tools) do
        if tool.tabX and x >= tool.tabX and x < tool.tabX + tool.tabW then Shell.switch(tool.id); return end
      end
    end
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
  if active.fullscreen or inContent(x, y) then call(active, "wheelmoved", dx, dy) end
end

-- a real controller reaches the active tool (the UI editor's menus take it)
function Shell.gamepadpressed(joystick, button)
  if prompt or settings.open then return end
  if active then call(active, "gamepadpressed", joystick, button) end
end

-- dropped files go to the active tool if it takes them, otherwise to the Code tool
function Shell.filedropped(file)
  if active and active.filedropped then call(active, "filedropped", file); return end
  if byId.code then
    Shell.switch("code")
    call(byId.code, "filedropped", file)
  end
end

return Shell
