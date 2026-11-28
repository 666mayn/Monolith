-- suite/tools/map.lua
-- The Map tool: a top-down 2D editor for voxel maps (map2d/), living inside the Monolith window.
-- It needs nothing but this repo (no g3d). Maps are plain Lua files in maps/ and use the same
-- "g3d-mapedit" format as the standalone 3D editor, so both open each other's files.
--
--   Ctrl+S save   Ctrl+O open   Ctrl+N new   Ctrl+G export to levels/   F1 help   F5 play-test
-- Everything else (tools, layers, palette, entities) is documented in map2d/editor.lua and F1.

local glue = require("suite.glue")
local Editor = require("map2d.editor")
local MapCore = require("map2d.map")

local Map = { id = "map", title = "Map" }

local shell, ed
local savedRepeat

-- every map under dir (inside the PROJECT), one folder level deep: "demo", "mylevel/mylevel_full", ...
local function listMaps(dir)
  local out, seen = {}, {}
  local function scan(d, prefix, depth)
    local dirs, files = glue.listFolder(d)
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
MapCore.io = {
  read = function(path) return glue.fs.read(path) end,
  write = function(path, text)
    local ok, err = glue.fs.write(path, text)
    if ok then return true, glue.projectName() .. "/" .. path end
    return false, err
  end,
}

local function create()
  local names = listMaps("maps")
  local first = names[1] and ("maps/" .. names[1] .. ".lua") or nil   -- nil: start on a blank map
  ed = Editor.new{
    d = glue.draw, host = glue.host, textWidth = glue.textWidth,
    isDown = love.keyboard.isDown,
    getMouse = love.mouse.getPosition,
    blocked = function() return shell.promptOpen() end,
    ask = function(opts) return shell.prompt(opts) end,
    toast = function(text, secs, kind) shell.toast(text, secs, kind) end,
    listMaps = listMaps,
    mapDir = "maps", gameDir = "levels",
    map = first,
  }
  local x, y, w, h = shell.contentRect()
  ed:layout(x, y, w, h)
end

function Map.load(sh) shell = sh end

-- an edited map that was never saved belongs to no project yet: it travels to the next one
local function unsavedNew() return ed ~= nil and ed.path == nil and ed:isModified() end

-- a different project: its own maps/ and levels/
function Map.projectChanged()
  if ed and not unsavedNew() then create() end      -- never entered yet: create() happens lazily in enter()
end

function Map.blocksSwitch() return ed ~= nil and ed.path ~= nil and ed:isModified() end

function Map.enter()
  savedRepeat = love.keyboard.hasKeyRepeat()
  love.keyboard.setKeyRepeat(true)
  if not ed then create() end
end

function Map.leave()
  love.keyboard.setKeyRepeat(savedRepeat)
  if ed then ed:endDrag(true) end   -- the map itself stays loaded: switching tools never loses work
end

function Map.layout(x, y, w, h) if ed then ed:layout(x, y, w, h) end end
function Map.update(dt) if ed then ed:update(dt) end end
function Map.draw(x, y, w, h) if ed then ed:draw(x, y, w, h) end end
function Map.status() return ed and ed:statusText() or "" end
function Map.dirty() return ed ~= nil and ed:isModified() end

function Map.keypressed(key, sc, isrepeat, mods) if ed then ed:keypressed(key, sc, isrepeat, mods) end end
function Map.mousepressed(x, y, b) if ed then ed:mousepressed(x, y, b) end end
function Map.mousereleased(x, y, b) if ed then ed:mousereleased(x, y, b) end end
function Map.mousemoved(x, y, dx, dy) if ed then ed:mousemoved(x, y, dx, dy) end end
function Map.wheelmoved(dx, dy) if ed then ed:wheelmoved(dx, dy) end end

-- dropping a map file on the window opens it (when it is a .lua inside maps/ or anywhere readable)
function Map.filedropped(file)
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
end

return Map
