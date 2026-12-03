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

function Map.load(sh) shell = sfx.wrap(sh) end

-- Pop-out windows: where the map editor is (file, unsaved edits, camera). The map text is only sent when it has
-- unsaved changes (or has no file yet); otherwise the other window opens the file. Undo history stays behind.
function Map.snapshot()
  if not ed then return nil end
  local s = { path = ed.path or false, modified = ed:isModified(), tool = ed.tool, layer = ed.layer, cur = ed.cur,
              cam = { x = ed.cam.x, y = ed.cam.y, zoom = ed.cam.zoom }, grid = ed.showGrid, isolate = ed.isolate }
  if s.modified or not ed.path then s.text = ed.map:serialize() end
  return s
end

function Map.restore(s)
  if type(s) ~= "table" then return end
  if not ed then create() end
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
Map.update = inMapFont(function(dt) if ed then ed:update(dt) end end)
Map.draw = inMapFont(function(x, y, w, h) if ed then ed:draw(x, y, w, h) end end)

-- the Map Editor Font changed: re-measure the editor's panels
function Map.refreshFont()
  if ed and shell then Map.layout(shell.contentRect()) end
end
function Map.status() return ed and ed:statusText() or "" end
function Map.dirty() return ed ~= nil and ed:isModified() end

Map.keypressed = inMapFont(function(key, sc, isrepeat, mods) if ed then ed:keypressed(key, sc, isrepeat, mods) end end)
Map.mousepressed = inMapFont(function(x, y, b) if ed then ed:mousepressed(x, y, b) end end)
Map.mousereleased = inMapFont(function(x, y, b) if ed then ed:mousereleased(x, y, b) end end)
Map.mousemoved = inMapFont(function(x, y, dx, dy) if ed then ed:mousemoved(x, y, dx, dy) end end)
Map.wheelmoved = inMapFont(function(dx, dy) if ed then ed:wheelmoved(dx, dy) end end)

-- dropping a map file on the window opens it (when it is a .lua inside maps/ or anywhere readable)
Map.filedropped = inMapFont(function(file)
  if not ed then return end
  local name = file:getFilename():gsub("\\", "/")
  if not glue.locate(name) then return shell.toast("Only maps inside your Monolith projects can be opened", 5, "error") end
  if not name:match("%.lua$") then return shell.toast("Drop a map .lua file", 3, "error") end
  ed:guard(function()
    local ok = file:open("r")
    local text = ok and file:read()
    file:close()
    local Mapmod = require("map2d.map")
    local m, err = Mapmod.deserialize(text or "", name:match("([^/]+)%.lua$"))
    if not m then return shell.toast("Not a map: " .. tostring(err), 4, "error") end
    ed:setMap(m, nil)
    shell.toast("Opened " .. name .. " (Save As to keep a copy in maps/)", 4)
  end)
end)

return Map
