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
}

local function tabH() return glue.host.lineHeight + 6 end

local function relayout()
  if not ws then return end
  ws:setRect(rect[1], rect[2] + tabH(), rect[3], math.max(0, rect[4] - tabH()))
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

function Code.load(sh)
  shell = sh
  ws = code.Workspace.new(glue.host, { root = glue.root(), onCommand = Code.onCommand })
  if glue.fs.read("main.lua") then ws:open("main.lua") end
end

function Code.enter()
  savedRepeat = love.keyboard.hasKeyRepeat()
  love.keyboard.setKeyRepeat(true)
end

function Code.leave()
  love.keyboard.setKeyRepeat(savedRepeat)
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
  if rect[1] ~= x or rect[2] ~= y or rect[3] ~= w or rect[4] ~= h or ws.rect[2] ~= y + tabH() then
    rect = { x, y, w, h }
    relayout()
  end
  local d, host = glue.draw, glue.host
  d.rect(x, y, w, h, C.bg)

  -- doc tab strip
  local th = tabH()
  d.rect(x, y, w, th, C.tab)
  tabRects = {}
  local tx = x
  for _, t in ipairs(ws:tabs()) do
    local label = t.name .. (t.modified and " *" or "")
    local tw = glue.textWidth(label) + 20
    if t.active then
      d.rect(tx, y, tw, th, C.tabActive)
      d.rect(tx, y + th - 2, tw, 2, C.line)
    end
    d.text(label, tx + 10, y + (th - host.lineHeight) / 2,
           t.doc.error and C.error or (t.active and C.text or C.dim))
    tabRects[#tabRects + 1] = { x = tx, w = tw, doc = t.doc }
    tx = tx + tw + 1
  end

  local cur = doc()
  if cur then
    cur.view.focused = true
    cur.view:draw(d)
  else
    local msg = { "No file open", "", "Ctrl+P  open a file", "Ctrl+N  new file", "or drop a file on the window" }
    for i, line in ipairs(msg) do
      d.text(line, x + 40, y + th + 40 + (i - 1) * host.lineHeight, i == 1 and C.text or C.dim)
    end
  end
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
  local d = doc()
  if d then d.view:textinput(t) end
end

function Code.mousepressed(x, y, button, presses)
  if y < rect[2] + tabH() then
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
  local d = doc()
  if d then d.view:mousemoved(x, y) end
end

function Code.mousereleased(x, y, button)
  local d = doc()
  if d then d.view:mousereleased(x, y, button) end
end

function Code.wheelmoved(dx, dy)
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
