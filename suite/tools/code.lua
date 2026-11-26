-- suite/tools/code.lua
-- The code editor tool: code.Workspace (tabs, save, lint, error jumping) wired to LÖVE through
-- suite/glue.lua, plus the things a window needs that the pure-Lua core does not have:
-- a doc tab strip, quick-open, find, go-to-line, save-as, drag-and-drop, zoom.
--
--   Ctrl+P / Ctrl+O  open file (fuzzy list of project files; type a path + Enter for others)
--   Ctrl+N new       Ctrl+W close (twice to discard)   Ctrl+S save   Ctrl+Shift+S save as
--   Ctrl+F find (Enter next, Shift+Enter previous)   F3 / Shift+F3   Ctrl+G go to line
--   Ctrl+E  jump to the file:line of an error message on the clipboard
--   Ctrl+PgUp/PgDn  switch file      Ctrl+= / Ctrl+- / Ctrl+0  zoom
--   File menu (top-left, or Alt+F): New / Open... / Save / Save As...  (same actions as the keys above)
--   plus everything in code/view.lua's keymap (undo, comment, duplicate line, ...)

local glue = require("suite.glue")
local code = require("code")

local Code = { id = "code", title = "Code" }

local ws, shell
local rect = { 0, 0, 800, 600 }
local tabRects = {}
local lastFind = ""
local armedClose, armedT = nil, 0
local pollT = 0
local savedRepeat

local C = {
  tab = { 0.12, 0.13, 0.17, 1 }, tabActive = { 0.095, 0.105, 0.135, 1 },
  text = { 0.88, 0.90, 0.95, 1 }, dim = { 0.50, 0.54, 0.62, 1 },
  error = { 0.95, 0.40, 0.40, 1 }, line = { 0.19, 0.30, 0.52, 1 },
  bg = { 0.095, 0.105, 0.135, 1 },
  bar = { 0.105, 0.115, 0.145, 1 }, menu = { 0.13, 0.145, 0.19, 1 }, menuSel = { 0.22, 0.34, 0.60, 1 },
}

local function tabH() return glue.host.lineHeight + 6 end
local function topH() return tabH() * 2 end      -- menu bar row + doc tab row

local function relayout()
  if not ws then return end
  ws:setRect(rect[1], rect[2] + topH(), rect[3], math.max(0, rect[4] - topH()))
end

local function doc() return ws and ws.active end

---------------------------------------------------------------- operations --

local function openPath(path)
  local d, err = ws:open(path)
  if not d then shell.toast("Cannot open: " .. tostring(err), 4, "error"); return nil end
  relayout()
  return d
end

local function quickOpen()
  shell.prompt{
    label = "Open", items = glue.listFiles(),
    onSubmit = function(text, item)
      if item then openPath(item); return end
      if text == "" then return end
      if glue.fs.read(text) then openPath(text); return end
      -- a path that does not exist yet: start an unsaved file for it
      local d = ws:newFile()
      d.path = text
      relayout()
      shell.toast("New file " .. text .. " (Ctrl+S creates it)", 3)
    end,
  }
end

local function saveAs()
  local d = doc()
  if not d then return end
  shell.prompt{
    label = "Save as", text = d.path or "untitled.lua",
    onSubmit = function(text)
      if text == "" then return end
      local ok, err = ws:save(d, text)
      if ok then shell.toast("Saved " .. text, 2, "ok") else shell.toast("Save failed: " .. tostring(err), 5, "error") end
    end,
  }
end

local function doFind(backwards)
  local d = doc()
  if not d then return end
  if lastFind == "" then return end
  local l, c1, c2 = d.buffer:find(lastFind, { backwards = backwards })
  if not l then shell.toast("Not found: " .. lastFind, 2, "error"); return end
  d.buffer:selectMatch(l, c1, c2)
  d.view:ensureCursorVisible()
  d.view:resetBlink()
end

local function openFind()
  local d = doc()
  if not d then return end
  local sel = d.buffer:selectedText()
  if sel and sel ~= "" and not sel:find("\n") then lastFind = sel end
  shell.prompt{
    label = "Find", text = lastFind, keepOpen = true,
    onChange = function(text)
      lastFind = text
      local sl, sc = d.buffer:selection()
      if sl then d.buffer:setCursor(sl, sc) end    -- search from the start of the current match
      doFind(false)
    end,
    onSubmit = function(_, _, mods) doFind(mods and mods.shift) end,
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

local function closeActive()
  local d = doc()
  if not d then return end
  local ok = ws:close(d, armedClose == d)
  if ok then armedClose = nil; return end
  armedClose, armedT = d, 3
  shell.toast("Unsaved changes in " .. ws:name(d) .. " - Ctrl+W again to discard", 3, "error")
end

local function cycle(dir)
  if #ws.docs < 2 then return end
  local idx = 1
  for i, d in ipairs(ws.docs) do if d == ws.active then idx = i end end
  ws.active = ws.docs[(idx - 1 + dir) % #ws.docs + 1]
end

local function jumpToClipboardError()
  local text = love.system.getClipboardText() or ""
  local d, e = ws:showError(text)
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
  elseif d.error then shell.toast(("Saved - syntax error line %d: %s"):format(d.error.line, d.error.message), 5, "error")
  else shell.toast("Saved " .. ws:name(d), 1.5, "ok") end
end

---------------------------------------------------------------- file menu --

local menu = { open = false, sel = 1 }
local menuRects = {}          -- { label = {x,y,w,h}, drop = {x,y,w,h}, rowH = n }

local function menuItems()
  local has = doc() ~= nil
  return {
    { label = "New",         key = "Ctrl+N",       enabled = true, run = function() ws:newFile(); relayout() end },
    { label = "Open...",     key = "Ctrl+O",       enabled = true, run = quickOpen },
    { label = "Save",        key = "Ctrl+S",       enabled = has,  run = saveActive },
    { label = "Save As...",  key = "Ctrl+Shift+S", enabled = has,  run = saveAs },
  }
end

local function inRect(x, y, r) return r and x >= r[1] and x < r[1] + r[3] and y >= r[2] and y < r[2] + r[4] end

local function openMenu()
  menu.open, menu.sel = true, 1
  for i, it in ipairs(menuItems()) do if it.enabled then menu.sel = i; break end end
end

-- index of the dropdown row under the mouse, or nil
local function menuRowAt(x, y)
  local r = menuRects.drop
  if not menu.open or not inRect(x, y, r) then return nil end
  local i = math.floor((y - r[2] - 2) / menuRects.rowH) + 1
  return menuItems()[i] and i or nil
end

local function runMenuItem(i)
  local it = menuItems()[i]
  menu.open = false                       -- close first: the action may open a prompt
  if it and it.enabled then it.run() end
end

local function menuStep(dir)
  local items = menuItems()
  local i = menu.sel
  for _ = 1, #items do
    i = (i - 1 + dir) % #items + 1
    if items[i].enabled then menu.sel = i; return end
  end
end

local function drawMenuBar(d, x, y, w, th)
  local host = glue.host
  d.rect(x, y, w, th, C.bar)
  local lw = glue.textWidth("File") + 20
  menuRects.label = { x, y, lw, th }
  if menu.open then d.rect(x, y, lw, th, C.menuSel) end
  d.text("File", x + 10, y + (th - host.lineHeight) / 2, menu.open and C.text or C.dim)
end

local function drawMenuDrop(d, x, y, th)
  if not menu.open then menuRects.drop = nil; return end
  local host = glue.host
  local items = menuItems()
  local rowH = host.lineHeight + 6
  local widest = 0
  for _, it in ipairs(items) do
    widest = math.max(widest, glue.textWidth(it.label) + glue.textWidth("    " .. it.key))
  end
  local dw, dh = widest + 28, #items * rowH + 4
  local dx, dy = x, y + th
  menuRects.drop, menuRects.rowH = { dx, dy, dw, dh }, rowH
  d.rect(dx - 1, dy - 1, dw + 2, dh + 2, C.line)
  d.rect(dx, dy, dw, dh, C.menu)
  for i, it in ipairs(items) do
    local ry = dy + 2 + (i - 1) * rowH
    if i == menu.sel and it.enabled then d.rect(dx, ry, dw, rowH, C.menuSel) end
    local col = it.enabled and C.text or C.dim
    d.text(it.label, dx + 12, ry + (rowH - host.lineHeight) / 2, col)
    d.text(it.key, dx + dw - 12 - glue.textWidth(it.key), ry + (rowH - host.lineHeight) / 2, C.dim)
  end
end

-- the view fired a non-editing command (see CodeView.keymap)
function Code.onCommand(cmd, d)
  if cmd == "save" then
    if not d.path then saveAs(); return end
    if d.buffer:isModified() then shell.toast("Save failed (is the location writable?)", 4, "error")
    elseif d.error then shell.toast(("Saved - syntax error line %d: %s"):format(d.error.line, d.error.message), 5, "error")
    else shell.toast("Saved " .. ws:name(d), 1.5, "ok") end
  elseif cmd == "find" then openFind()
  elseif cmd == "findNext" then if lastFind == "" then openFind() else doFind(false) end
  elseif cmd == "findPrev" then if lastFind == "" then openFind() else doFind(true) end
  elseif cmd == "gotoLine" then gotoLine()
  elseif cmd == "complete" then shell.toast("Autocomplete is not wired up yet", 2)
  end
end

--------------------------------------------------------------------- tool API --

-- a fresh workspace for the current project (startup, and whenever the project changes)
local function newWorkspace()
  ws = code.Workspace.new(glue.host, { root = glue.projectRoot(), onCommand = Code.onCommand })
  armedClose, armedT, lastFind = nil, 0, ""
  menu.open = false
  if glue.fs.read("main.lua") then ws:open("main.lua") end
  relayout()
end

function Code.load(sh)
  shell = sh
  newWorkspace()
end

-- the shell only calls this when nothing is unsaved, so every tab can simply go
function Code.projectChanged()
  newWorkspace()
end

function Code.enter()
  savedRepeat = love.keyboard.hasKeyRepeat()
  love.keyboard.setKeyRepeat(true)
end

function Code.leave()
  love.keyboard.setKeyRepeat(savedRepeat)
  menu.open = false
end

function Code.layout(x, y, w, h)
  rect = { x, y, w, h }
  relayout()
end

function Code.update(dt)
  local d = doc()
  if d then d.view:update(dt) end
  if armedT > 0 then armedT = armedT - dt; if armedT <= 0 then armedClose = nil end end
  pollT = pollT + dt
  if pollT >= 1 then
    pollT = 0
    for _, r in ipairs(ws:checkExternal()) do
      local name = ws:name(r.doc)
      if r.result == "reloaded" then shell.toast(name .. " changed on disk - reloaded (Ctrl+Z undoes)", 3)
      else shell.toast(name .. " changed on disk but you have unsaved edits", 5, "error") end
    end
  end
end

function Code.draw(x, y, w, h)
  if rect[1] ~= x or rect[2] ~= y or rect[3] ~= w or rect[4] ~= h or ws.rect[2] ~= y + topH() then
    rect = { x, y, w, h }
    relayout()
  end
  local d, host = glue.draw, glue.host
  d.rect(x, y, w, h, C.bg)

  local th = tabH()
  drawMenuBar(d, x, y, w, th)

  -- doc tab strip (second row)
  local ty = y + th
  d.rect(x, ty, w, th, C.tab)
  tabRects = {}
  local tx = x
  for _, t in ipairs(ws:tabs()) do
    local label = t.name .. (t.modified and " *" or "")
    local tw = glue.textWidth(label) + 20
    if t.active then
      d.rect(tx, ty, tw, th, C.tabActive)
      d.rect(tx, ty + th - 2, tw, 2, C.line)
    end
    d.text(label, tx + 10, ty + (th - host.lineHeight) / 2,
           t.doc.error and C.error or (t.active and C.text or C.dim))
    tabRects[#tabRects + 1] = { x = tx, w = tw, doc = t.doc }
    tx = tx + tw + 1
  end

  local cur = doc()
  if cur then
    cur.view.focused = not menu.open
    cur.view:draw(d)
  else
    local msg = { "No file open", "", "Ctrl+P  open a file", "Ctrl+N  new file", "Alt+F   File menu", "or drop a file on the window" }
    for i, line in ipairs(msg) do
      d.text(line, x + 40, y + 2 * th + 40 + (i - 1) * host.lineHeight, i == 1 and C.text or C.dim)
    end
  end

  drawMenuDrop(d, x, y, th)      -- last: the dropdown sits on top of the editor
end

function Code.status()
  local cur = doc()
  if not cur then return "No file open" end
  local s = ("%s    Ln %d, Col %d    %d lines"):format(ws:name(cur), cur.buffer.cl, cur.buffer.cc + 1, cur.buffer:lineCount())
  if cur.error then s = s .. ("    !! line %d: %s"):format(cur.error.line, cur.error.message) end
  return s
end

function Code.dirty()
  for _, dd in ipairs(ws.docs) do if dd.buffer:isModified() then return true end end
  return false
end

function Code.keypressed(key, sc, isrepeat, mods)
  mods = mods or glue.mods()
  if menu.open then                       -- the open menu owns the keyboard
    if key == "escape" or (mods.alt and key == "f") then menu.open = false
    elseif key == "up" then menuStep(-1)
    elseif key == "down" then menuStep(1)
    elseif key == "return" or key == "kpenter" then runMenuItem(menu.sel) end
    return
  end
  if mods.alt and not mods.ctrl and key == "f" and not isrepeat then openMenu(); return end
  if mods.ctrl and not mods.alt then
    if (key == "p" or key == "o") and not isrepeat then quickOpen(); return
    elseif key == "n" and not isrepeat then ws:newFile(); relayout(); return
    elseif key == "w" and not isrepeat then closeActive(); return
    elseif key == "e" and not isrepeat then jumpToClipboardError(); return
    elseif key == "s" and mods.shift and not isrepeat then saveAs(); return
    elseif key == "pageup" then cycle(-1); return
    elseif key == "pagedown" then cycle(1); return
    elseif key == "=" or key == "+" or key == "kp+" then zoom(1); return
    elseif key == "-" or key == "kp-" then zoom(-1); return
    elseif key == "0" or key == "kp0" then zoom(0); return
    end
  end
  local d = doc()
  if d then d.view:keypressed(key, mods) end
end

function Code.textinput(t)
  if menu.open then return end            -- e.g. the character Alt+F types on some keyboards
  local d = doc()
  if d then d.view:textinput(t) end
end

function Code.mousepressed(x, y, button, presses)
  if button == 1 and inRect(x, y, menuRects.label) then      -- the "File" label toggles the menu
    if menu.open then menu.open = false else openMenu() end
    return
  end
  if menu.open then                       -- any other click: pick a row, or just dismiss
    local i = menuRowAt(x, y)
    menu.open = false
    if button == 1 and i then runMenuItem(i) end
    return
  end
  if y < rect[2] + tabH() then return end                    -- rest of the menu bar: nothing there
  if y < rect[2] + topH() then
    for _, r in ipairs(tabRects) do
      if x >= r.x and x < r.x + r.w then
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
  if menu.open then
    local i = menuRowAt(x, y)
    if i and menuItems()[i].enabled then menu.sel = i end
    return
  end
  local d = doc()
  if d then d.view:mousemoved(x, y) end
end

function Code.mousereleased(x, y, button)
  local d = doc()
  if d then d.view:mousereleased(x, y, button) end
end

function Code.wheelmoved(dx, dy)
  if menu.open then return end
  local d = doc()
  if d then d.view:wheelmoved(dx, dy, glue.mods()) end
end

function Code.filedropped(file)
  local path = file:getFilename()
  if openPath(path) then shell.toast("Opened " .. path, 2) end
end

-- exposed for other tools (e.g. "open this script from the map editor")
function Code.open(path) return openPath(path) end
function Code.workspace() return ws end

return Code
