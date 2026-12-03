-- suite/tools/map.lua
-- The Map tool: a top-down 2D editor for voxel maps (map2d/), living inside the Monolith window.
-- It needs nothing but this repo (no g3d). Maps are plain Lua files in maps/ and use the same
-- "g3d-mapedit" format as the standalone 3D editor, so both open each other's files.
--
--   Ctrl+S save   Ctrl+O open   Ctrl+N new   Ctrl+G export to levels/   F1 help   F5 play-test
-- Everything else (tools, layers, palette, entities) is documented in map2d/editor.lua and F1.

local glue = require("suite.glue")
local Project = require("suite.project")      -- the one active project (or the no-project fallback)
local Editor = require("map2d.editor")
local MapCore = require("map2d.map")
local Tiled = require("tiled")
local sfx = require("suite.sfx")              -- satisfaction sounds: save, delete, error toast, hint dismiss

local Map = { id = "map", title = "Map" }

-- Options > Map Editor Font: while any Map function runs, text is measured / drawn with the map font slot
-- (glue.lua); the rest of the suite keeps the Suite Font. Always switches back, even on an error.
local unpack = unpack or table.unpack   -- LuaJIT / 5.1 vs 5.2+ (Windows LOVE has no table.pack / table.unpack)
local function pack2(...) return { n = select("#", ...), ... } end

local function inMapFont(fn)
  return function(...)
    local prev = glue.useFont("map")
    local r = pack2(pcall(fn, ...))
    glue.useFont(prev)
    if not r[1] then error(r[2], 0) end
    return unpack(r, 2, r.n)
  end
end

-- Options > Map Editor Themes: recolors the panels around the map (never the map itself) by writing
-- into Editor.theme in place. See suite/themes.lua.
local themes = require("suite.themes")
function Map.applyTheme(id)
  local def = themes.byId(id).map
  for k, c in pairs(def) do Editor.theme[k] = { c[1], c[2], c[3], c[4] or 1 } end
end

local shell, ed
local savedRepeat
local tiledView = nil   -- active when viewing a Tiled (.tmj / .json / Tiled .lua) map

-- every map under dir (inside the PROJECT), one folder level deep: "demo", "mylevel/mylevel_full", ...
local function listMaps(dir)
  local out, seen = {}, {}
  local function scan(d, prefix, depth)
    local dirs, files = Project.list(d)
    for _, f in ipairs(files) do
      local n = f:match("^(.*)%.lua$")
      if n and not seen[prefix .. n] then seen[prefix .. n] = true; out[#out + 1] = prefix .. n end
    end
    if depth < 2 then
      for _, f in ipairs(dirs) do scan(d .. "/" .. f, prefix .. f .. "/", depth + 1) end
    end
  end
  scan(dir, "", 1)
  table.sort(out)
  return out
end

-- the map core reads/writes through the project (glue.fs), not love.filesystem / Monolith's own folder
-- (no project open: Monolith's own maps/ + levels/, see suite/project.lua)
MapCore.io = {
  read = function(path) return Project.read(path) end,
  write = function(path, text)
    local ok, err = Project.write(path, text)
    if ok then return true, Project.name() .. "/" .. path end
    return false, err
  end,
}

local create
create = inMapFont(function()
  local P = Project.get()
  local names = listMaps(P.rel.maps)
  -- nil: start on a blank map (also with no project open: Monolith's demo maps are opened on request, not on start)
  local first = (P.loaded and names[1]) and (P.rel.maps .. "/" .. names[1] .. ".lua") or nil
  ed = Editor.new{
    d = glue.draw, host = glue.host, textWidth = glue.textWidth,
    isDown = love.keyboard.isDown,
    getMouse = love.mouse.getPosition,
    blocked = function() return shell.promptOpen() end,
    ask = function(opts) return shell.prompt(opts) end,
    toast = function(text, secs, kind) shell.toast(text, secs, kind) end,     -- shell is sfx-wrapped: errors sound off
    sound = function(name) sfx.play(name) end,
    listMaps = listMaps,
    mapDir = P.rel.maps, gameDir = P.rel.levels,
    hintAllowed = function() return glue.hintAllowed("map") end,   -- Options > Hints, GOT IT = this session
    hintDismiss = function() sfx.play("hint"); glue.dismissHint("map") end,
    map = first,
  }
  local x, y, w, h = shell.contentRect()
  ed:layout(x, y, w, h)
end)

local function openTiled(relPath, projName)
  local readFn = function(p)
    if projName and projName ~= "" then return glue.readFile(projName, p) end
    return Project.read(p)
  end
  local m, err = Tiled.load(relPath, { read = readFn })
  if not m then
    shell.toast("Tiled load failed: " .. tostring(err), 4, "error")
    return false
  end
  local cx, cy = 0, 0
  if m.orientation == "isometric" then
    cx = 0
    cy = (m.height * m.tileheight) * 0.25
  else
    cx = (m.width * m.tilewidth) * 0.5
    cy = (m.height * m.tileheight) * 0.5
  end
  tiledView = {
    map = m, path = relPath, projName = projName,
    cam = { x = cx, y = cy, zoom = 1 },
    showObjects = true, dragging = false,
    mtime = Project.mtime and Project.mtime(relPath) or nil,
    reloadT = 0, layerRects = {}, btns = {},
  }
  shell.toast(("Tiled (%s): %s"):format(m.orientation, relPath), 3, "ok")
  return true
end

local function listTiledMaps()
  local out = {}
  local function scan(d, prefix, depth)
    local dirs, files = Project.list(d)
    for _, f in ipairs(files) do
      if f:match("%.tmj$") or f:match("%.json$") or f:match("%.lua$") then
        out[#out + 1] = prefix .. f
      end
    end
    if depth < 2 then
      for _, sub in ipairs(dirs) do scan(d .. "/" .. sub, prefix .. sub .. "/", depth + 1) end
    end
  end
  scan(Project.get().rel.maps, "", 1)
  table.sort(out)
  return out
end

local function promptOpenTiled()
  local P = Project.get()
  local choices = listTiledMaps()
  shell.prompt{
    label = "Open Tiled map (.tmj / .json / Tiled .lua) in " .. P.rel.maps .. "/",
    text = choices[1] or "",
    selectAll = true,
    onSubmit = function(text)
      text = (text or ""):match("^%s*(.-)%s*$")
      if text == "" then return end
      local rel = text:find("/", 1, true) and text or (P.rel.maps .. "/" .. text)
      if not openTiled(rel, P.loaded and P.name or nil) then return "keep" end
    end,
  }
end

local function drawTiledView(x, y, w, h)
  local lg = love and love.graphics
  if not (lg and tiledView) then return end
  local m = tiledView.map
  local T = Editor.theme
  local panelW = 240
  local viewW = math.max(100, w - panelW)
  local lh = glue.host.lineHeight

  -- Canvas background + scissor
  lg.setScissor(x, y, viewW, h)
  lg.setColor(T.backdrop)
  lg.rectangle("fill", x, y, viewW, h)
  lg.push()
  lg.translate(x + viewW * 0.5, y + h * 0.5)
  lg.scale(tiledView.cam.zoom, tiledView.cam.zoom)
  lg.translate(-tiledView.cam.x, -tiledView.cam.y)
  m:draw({ showObjects = tiledView.showObjects })
  lg.pop()
  lg.setScissor()

  -- Right sidebar panel
  local px = x + viewW
  lg.setColor(T.panel)
  lg.rectangle("fill", px, y, panelW, h)
  lg.setColor(T.border)
  lg.rectangle("fill", px, y, 1, h)

  local cx, cy = px + 10, y + 10
  lg.setColor(T.header)
  lg.rectangle("fill", px + 1, y, panelW - 1, lh + 10)
  lg.setColor(1, 1, 1, 1)
  lg.print("TILED VIEW  (" .. m.orientation .. ")", cx, y + 5)
  cy = y + lh + 18

  lg.setColor(0.82, 0.85, 0.92, 1)
  lg.print(m.path:match("([^/]+)$") or m.path, cx, cy); cy = cy + lh + 2
  lg.setColor(0.55, 0.60, 0.70, 1)
  lg.print(("Grid: %dx%d  Tile: %dx%d"):format(m.width, m.height, m.tilewidth, m.tileheight), cx, cy); cy = cy + lh + 2
  lg.print(("Tilesets: %d  Objects: %d"):format(#m.tilesets, #m.objects), cx, cy); cy = cy + lh + 10

  -- Buttons
  tiledView.btns = {}
  local function btn(id, label)
    local bw, bh = panelW - 20, lh + 8
    lg.setColor(T.button)
    lg.rectangle("fill", cx, cy, bw, bh)
    lg.setColor(T.border)
    lg.rectangle("line", cx, cy, bw, bh)
    lg.setColor(0.90, 0.92, 0.97, 1)
    lg.print(label, cx + 8, cy + 4)
    tiledView.btns[#tiledView.btns + 1] = { id = id, x = cx, y = cy, w = bw, h = bh }
    cy = cy + bh + 6
  end
  btn("objects", "Objects: " .. (tiledView.showObjects and "ON (O)" or "OFF (O)"))
  btn("reset",   "Reset View (0)")
  btn("reload",  "Reload Map (R)")
  btn("exit",    "Back to 2D Editor (Esc)")
  cy = cy + 6

  -- Layers
  lg.setColor(0.55, 0.60, 0.70, 1)
  lg.print("LAYERS (click to toggle)", cx, cy); cy = cy + lh + 4
  tiledView.layerRects = {}
  for i, layer in ipairs(m.layers) do
    if cy + lh > y + h - 8 then break end
    local box = layer.visible and "[x] " or "[ ] "
    lg.setColor(layer.visible and { 0.45, 0.85, 0.55, 1 } or { 0.50, 0.54, 0.62, 1 })
    lg.print(box .. layer.name, cx, cy)
    tiledView.layerRects[#tiledView.layerRects + 1] = { idx = i, x = cx, y = cy, w = panelW - 20, h = lh }
    cy = cy + lh + 2
  end
end

function Map.load(sh) shell = sfx.wrap(sh) end

-- Pop-out windows: where the map editor is (file, unsaved edits, camera). The map text is only sent when it has
-- unsaved changes (or has no file yet); otherwise the other window opens the file. Undo history stays behind.
function Map.snapshot()
  if not ed then return nil end
  local s = { path = ed.path or false, modified = ed:isModified(), tool = ed.tool, layer = ed.layer, cur = ed.cur,
              cam = { x = ed.cam.x, y = ed.cam.y, zoom = ed.cam.zoom }, grid = ed.showGrid, isolate = ed.isolate }
  if s.modified or not ed.path then s.text = ed.map:serialize() end
  if tiledView then
    s.tiled = { path = tiledView.path, projName = tiledView.projName or false, cam = tiledView.cam, showObjects = tiledView.showObjects }
  end
  return s
end

function Map.restore(s)
  if type(s) ~= "table" then return end
  if not ed then create() end
  if type(s.tiled) == "table" and s.tiled.path then
    if openTiled(s.tiled.path, s.tiled.projName or nil) then
      if type(s.tiled.cam) == "table" then tiledView.cam = s.tiled.cam end
      if s.tiled.showObjects ~= nil then tiledView.showObjects = s.tiled.showObjects end
    end
  else
    tiledView = nil
  end
  local m
  if type(s.text) == "string" then
    m = MapCore.deserialize(s.text, s.path and tostring(s.path):match("([^/]+)%.lua$") or "untitled")
  elseif s.path then
    m = MapCore.load(s.path)
  end
  if m then
    ed:setMap(m, s.path or nil)
    if s.modified then ed.savedVersion = -1 end            -- unsaved edits arrive as unsaved edits
  end
  if type(s.cam) == "table" then ed.cam.x, ed.cam.y, ed.cam.zoom = s.cam.x or ed.cam.x, s.cam.y or ed.cam.y, s.cam.zoom or ed.cam.zoom end
  if s.tool then pcall(ed.setTool, ed, s.tool) end
  if type(s.layer) == "number" then ed.layer = s.layer end
  if type(s.cur) == "number" then ed.cur = math.max(1, math.min(#ed.map.palette, s.cur)) end
  if s.grid ~= nil then ed.showGrid = s.grid end
  if s.isolate ~= nil then ed.isolate = s.isolate end
end

-- an edited map that was never saved belongs to no project yet: it travels to the next one
local function unsavedNew() return ed ~= nil and ed.path == nil and ed:isModified() end

-- a different project: its own maps/ and levels/
function Map.projectChanged()
  tiledView = nil
  if ed and not unsavedNew() then create() end      -- never entered yet: create() happens lazily in enter()
end

function Map.blocksSwitch() return ed ~= nil and ed.path ~= nil and ed:isModified() end

Map.enter = inMapFont(function()
  savedRepeat = love.keyboard.hasKeyRepeat()
  love.keyboard.setKeyRepeat(true)
  if not ed then create() end
end)

Map.leave = inMapFont(function()
  love.keyboard.setKeyRepeat(savedRepeat)
  if ed then ed:endDrag(true) end   -- the map itself stays loaded: switching tools never loses work
end)

Map.layout = inMapFont(function(x, y, w, h) if ed then ed:layout(x, y, w, h) end end)
Map.update = inMapFont(function(dt)
  if tiledView then
    tiledView.reloadT = tiledView.reloadT + dt
    if tiledView.reloadT >= 0.6 then
      tiledView.reloadT = 0
      local mt = Project.mtime and Project.mtime(tiledView.path)
      if mt and tiledView.mtime and mt ~= tiledView.mtime then
        local cam, showObj = tiledView.cam, tiledView.showObjects
        if openTiled(tiledView.path, tiledView.projName) then
          tiledView.cam, tiledView.showObjects = cam, showObj
        end
      end
    end
    return
  end
  if ed then ed:update(dt) end
end)

Map.draw = inMapFont(function(x, y, w, h)
  if tiledView then drawTiledView(x, y, w, h); return end
  if ed then ed:draw(x, y, w, h) end
end)

-- the Map Editor Font changed: re-measure the editor's panels
function Map.refreshFont()
  if ed and shell then Map.layout(shell.contentRect()) end
end
function Map.status()
  if tiledView then
    local m = tiledView.map
    return ("Tiled (%s)  |  %s  |  %dx%d  |  Esc: 2D Editor  R: Reload  O: Objects"):format(
      m.orientation, m.path, m.width, m.height)
  end
  return ed and ed:statusText() or ""
end
function Map.dirty() return ed ~= nil and ed:isModified() end

Map.keypressed = inMapFont(function(key, sc, isrepeat, mods)
  mods = mods or {}
  if tiledView then
    local step = 32 / math.max(0.25, tiledView.cam.zoom)
    if key == "escape" then tiledView = nil
    elseif key == "o" and not isrepeat then tiledView.showObjects = not tiledView.showObjects
    elseif key == "0" then tiledView.cam.zoom = 1
    elseif key == "r" and not isrepeat then
      local cam, showObj = tiledView.cam, tiledView.showObjects
      if openTiled(tiledView.path, tiledView.projName) then tiledView.cam, tiledView.showObjects = cam, showObj end
    elseif key == "left" or key == "a" then tiledView.cam.x = tiledView.cam.x - step
    elseif key == "right" or key == "d" then tiledView.cam.x = tiledView.cam.x + step
    elseif key == "up" or key == "w" then tiledView.cam.y = tiledView.cam.y - step
    elseif key == "down" or key == "s" then tiledView.cam.y = tiledView.cam.y + step
    end
    return
  end
  if mods.ctrl and key == "t" and not isrepeat then promptOpenTiled(); return end
  if ed then ed:keypressed(key, sc, isrepeat, mods) end
end)

Map.mousepressed = inMapFont(function(x, y, b)
  if tiledView then
    for _, btn in ipairs(tiledView.btns or {}) do
      if x >= btn.x and x < btn.x + btn.w and y >= btn.y and y < btn.y + btn.h then
        if btn.id == "objects" then tiledView.showObjects = not tiledView.showObjects
        elseif btn.id == "reset" then tiledView.cam.zoom = 1
        elseif btn.id == "reload" then
          local cam, showObj = tiledView.cam, tiledView.showObjects
          if openTiled(tiledView.path, tiledView.projName) then tiledView.cam, tiledView.showObjects = cam, showObj end
        elseif btn.id == "exit" then tiledView = nil end
        return
      end
    end
    for _, r in ipairs(tiledView.layerRects or {}) do
      if x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h then
        local l = tiledView.map.layers[r.idx]
        if l then l.visible = not l.visible end
        return
      end
    end
    tiledView.dragging = true
    return
  end
  if ed then ed:mousepressed(x, y, b) end
end)

Map.mousereleased = inMapFont(function(x, y, b)
  if tiledView then tiledView.dragging = false; return end
  if ed then ed:mousereleased(x, y, b) end
end)

Map.mousemoved = inMapFont(function(x, y, dx, dy)
  if tiledView then
    if tiledView.dragging then
      tiledView.cam.x = tiledView.cam.x - dx / tiledView.cam.zoom
      tiledView.cam.y = tiledView.cam.y - dy / tiledView.cam.zoom
    end
    return
  end
  if ed then ed:mousemoved(x, y, dx, dy) end
end)

Map.wheelmoved = inMapFont(function(dx, dy)
  if tiledView then
    local factor = dy > 0 and 1.15 or (1 / 1.15)
    tiledView.cam.zoom = math.max(0.2, math.min(6.0, tiledView.cam.zoom * factor))
    return
  end
  if ed then ed:wheelmoved(dx, dy) end
end)

-- dropping a map file on the window opens it (Tiled .tmj/.json/.lua OR g3d-mapedit .lua)
Map.filedropped = inMapFont(function(file)
  if not ed then return end
  local name = file:getFilename():gsub("\\", "/")
  local projName, rel = glue.locate(name)
  if not projName then return shell.toast("Only maps inside your Monolith projects can be opened", 5, "error") end
  local isJson = name:match("%.tmj$") or name:match("%.json$")
  local isLua  = name:match("%.lua$")
  if not isJson and not isLua then return shell.toast("Drop a .tmj, .json, or .lua map file", 3, "error") end
  ed:guard(function()
    local ok = file:open("r")
    local text = ok and file:read()
    file:close()
    if isJson or (text and Tiled.parse(text, name)) then
      if openTiled(rel, projName) then return end
    end
    local Mapmod = require("map2d.map")
    local m, err = Mapmod.deserialize(text or "", name:match("([^/]+)%.lua$"))
    if not m then return shell.toast("Not a map: " .. tostring(err), 4, "error") end
    tiledView = nil
    ed:setMap(m, nil)
    shell.toast("Opened " .. name .. " (Save As to keep a copy in maps/)", 4)
  end)
end)

return Map
