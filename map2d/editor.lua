-- map2d/editor.lua
-- A top-down 2D editor for the same voxel map format the g3d map editor uses (g3d-mapedit v1).
-- You look straight down the Z axis at ONE layer (z) of the map; layers below it show through,
-- darkened. Maps saved here open in the 3D editor and vice versa.
--
-- Pure Lua: nothing in here touches love.*. Everything it needs from the outside comes in
-- through Editor.new(opts) (see below), so tests/test_map2d.lua can drive it headless.
--
--   opts.d          draw table: rect(x,y,w,h,color) text(s,x,y,color) line(x1,y1,x2,y2,color,w)
--                   frame(x,y,w,h,color,t) clip(x,y,w,h) unclip()          (suite/glue.lua's)
--   opts.host       { lineHeight, charWidth }
--   opts.textWidth  function(s) -> pixels        (default #s * charWidth)
--   opts.isDown     function(key, ...) -> bool   keyboard poll (love.keyboard.isDown)
--   opts.getMouse   function() -> x, y
--   opts.blocked    function() -> bool           true while a shell prompt owns the keyboard
--   opts.ask        function{label,text,items,onSubmit}   one-line prompt (Shell.prompt)
--   opts.toast      function(text, secs, kind)   kind = "error" | "ok" | nil
--   opts.listMaps   function(dir) -> { "demo", "sub/other", ... }
--   opts.mapDir ("maps")  opts.gameDir ("levels")  opts.map (path to open)
--   opts.entityTypes   list shaped like map2d/entities.lua (the built-in types)      opts.palette  function -> fresh palette
--                      Entity types made in the editor ("+ New Entity") live in the map file (map.entityTypes).
--
-- Space for you: the editor draws into the rectangle given to layout(x, y, w, h).

local BASE = ((...) or ""):match("^(.*%.)[^.]+$") or ""
local Map = require(BASE .. "map")
local History = require(BASE .. "history")
local Entities = require(BASE .. "entities")
local Routes = require(BASE .. "routes")
local Surfaces = require(BASE .. "surfaces")

local floor, ceil, max, min, abs, cos, sin, rad = math.floor, math.ceil, math.max, math.min, math.abs,
  math.cos, math.sin, math.rad

local Editor = {}
Editor.__index = Editor

Editor.TOOLS = {
  { id = "pencil", label = "Pencil", key = "1", hint = "Pencil: LMB place, RMB erase. Drag to paint a line of blocks." },
  { id = "box",    label = "Box",    key = "2", hint = "Box: drag a rectangle. LMB fills it, RMB carves it out." },
  { id = "paint",  label = "Paint",  key = "3", hint = "Paint: LMB changes the type of blocks that are already there." },
  { id = "pick",   label = "Pick",   key = "4", hint = "Pick: click a block to use its type (shortcut: I)." },
  { id = "entity", label = "Entity", key = "5", hint = "Entity: LMB places the chosen type (click one to move it), RMB deletes. Shift = free placement." },
  { id = "select", label = "Select", key = "6", hint = "Select: click an entity to inspect it, drag to move it." },
  { id = "fill",   label = "Fill",   key = "7", hint = "Fill: LMB flood-fills the connected area on this layer, RMB flood-erases it." },
}
local TOOL_BY_ID, TOOL_BY_KEY = {}, {}
for _, t in ipairs(Editor.TOOLS) do TOOL_BY_ID[t.id] = t; TOOL_BY_KEY[t.key] = t.id end
local ENTITY_TOOLS = { entity = true, select = true }

local MAX_BOX = 250000       -- cells in one Box drag
local FILL_CAP = 60000       -- cells one Fill may touch
local DEPTH = 6              -- how many layers below the current one show through
local KEY_W = 16384          -- cell key = (x + 8192) + (y + 8192) * KEY_W
local MIN_ZOOM, MAX_ZOOM = 3, 96

Editor.theme = {
  bg      = { 0.085, 0.09, 0.115, 1 },
  backdrop = { 0.085, 0.09, 0.115, 1 },   -- the fill behind the panels (themable); `bg` is the map viewport itself
  panel   = { 0.115, 0.125, 0.16, 1 },
  header  = { 0.085, 0.092, 0.12, 1 },
  button  = { 0.17, 0.19, 0.245, 1 },
  hover   = { 0.23, 0.26, 0.34, 1 },
  active  = { 0.19, 0.30, 0.52, 1 },
  primary = { 0.20, 0.40, 0.72, 1 },
  primaryHover = { 0.28, 0.50, 0.86, 1 },
  border  = { 0.24, 0.26, 0.33, 1 },
  text    = { 0.90, 0.92, 0.96, 1 },
  dim     = { 0.52, 0.56, 0.65, 1 },
  accent  = { 0.38, 0.68, 1.00, 1 },
  warn    = { 1.00, 0.76, 0.28, 1 },
  bad     = { 0.95, 0.40, 0.40, 1 },
  good    = { 0.45, 0.85, 0.55, 1 },
  gridA   = { 1, 1, 1, 0.06 },
  gridB   = { 1, 1, 1, 0.16 },
  axis    = { 0.95, 0.45, 0.45, 0.55 },
  shade   = { 0, 0, 0, 0.55 },
}
local T = Editor.theme

local function inRect(px, py, x, y, w, h) return px >= x and px < x + w and py >= y and py < y + h end
local function clamp(v, lo, hi) return max(lo, min(hi, v)) end
local function snap(v, step) return floor(v / step + 0.5) * step end
local function cellKey(x, y) return (x + 8192) + (y + 8192) * KEY_W end

local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end

local function fmt(v)
  if v == floor(v) then return string.format("%d", v) end
  return (string.format("%.3f", v):gsub("0+$", ""):gsub("%.$", ""))
end

local function toHex(c)
  return string.format("#%02x%02x%02x", floor(c[1] * 255 + 0.5), floor(c[2] * 255 + 0.5), floor(c[3] * 255 + 0.5))
end

-- "#rrggbb" / "rrggbb" / "#rgb" -> r,g,b (0..1) or nil
local function parseHex(s)
  s = (s or ""):match("^%s*#?(%x+)%s*$")
  if not s then return nil end
  if #s == 3 then s = s:gsub(".", "%0%0") end
  if #s ~= 6 then return nil end
  return tonumber(s:sub(1, 2), 16) / 255, tonumber(s:sub(3, 4), 16) / 255, tonumber(s:sub(5, 6), 16) / 255
end
Editor.toHex, Editor.parseHex = toHex, parseHex

local function sanitize(name)
  name = (name or ""):gsub("%.lua$", ""):gsub("\\", "/"):gsub("[^%w_%-%./]", "_")
  name = name:gsub("%.%.+", "_"):gsub("//+", "/"):gsub("^/", ""):gsub("/$", "")
  return name
end
Editor.sanitize = sanitize

---------------------------------------------------------------- setup ----

function Editor.new(opts)
  opts = opts or {}
  local self = setmetatable({}, Editor)
  self.d = assert(opts.d, "Editor.new: opts.d (draw table) is required")
  self.host = opts.host or { lineHeight = 16, charWidth = 8 }
  self.tw = opts.textWidth or function(s) return #s * self.host.charWidth end
  self.isDown = opts.isDown or function() return false end
  self.getMouse = opts.getMouse or function() return 0, 0 end
  self.blocked = opts.blocked or function() return false end
  self.ask = opts.ask
  self.notify = opts.toast or function() end
  self.listMapsFn = opts.listMaps
  self.mapDir = opts.mapDir or "maps"
  self.gameDir = opts.gameDir or "levels"
  self.newPalette = opts.palette
  self.onExport = opts.onExport
  -- Hints (Options > Hints). hintAllowed() -> false while hints are Off or the card was put away this session;
  -- hintDismiss() records GOT IT for the session. Both optional: without them the card follows self.tipOff.
  self.hintAllowed = opts.hintAllowed
  self.hintDismiss = opts.hintDismiss
  -- optional sound hook: sound("save" | "delete"); the host decides what (if anything) plays
  self.sound = opts.sound or function() end

  local list = {}
  for _, def in ipairs(opts.entityTypes or Entities.defaults) do
    local c = {}
    for k, v in pairs(def) do c[k] = v end
    c.group = c.group or "General"
    list[#list + 1] = c
  end
  self.builtinTypes = list
  self.entityType = list[1] and list[1].name
  self.tipOff = false                     -- the first-steps card (see drawTip)

  self.tool, self.cur = "pencil", 1
  self.layer = 0
  self.showGrid, self.isolate = true, false
  self.mode = "edit"                      -- "edit" | "play"
  self.cam = { x = 8, y = 8, zoom = 24 }
  self.x, self.y, self.w, self.h = 0, 0, 800, 600
  self.hits, self.hint = {}, nil
  self.palScroll, self.entScroll, self.inspScroll = 0, 0, 0
  self.rev, self.topKey = 0, nil
  self.mx, self.my = self.getMouse()
  self.status_ = ""

  self:setMap(Editor.starterMap(self.newPalette), nil)
  self.layer = 1
  self:computeViewport()
  self:focusMap()
  if opts.map then
    local ok, err = self:openPath(opts.map)
    if not ok then self:flash("Could not open " .. opts.map .. ": " .. tostring(err), 5, true) end
  end
  return self
end

function Editor.starterMap(newPalette)
  local m = Map.new(newPalette and { palette = newPalette() } or nil)
  local floorId = Surfaces.find(m.palette, "default") or 1
  m:fillBox(0, 0, 0, 15, 15, 0, floorId)
  m.dirty = {}
  return m
end

function Editor:setMap(map, path)
  self.map = map
  self.hist = History.new(map)
  self.path = path
  self.savedVersion = self.hist.version
  self.paletteModified = false
  self.sel, self.drag, self.pan = nil, nil, nil
  self.cur = clamp(self.cur, 1, max(1, #map.palette))
  self.map.dirty = {}
  self.rev = self.rev + 1
  -- open on the layer a player would stand on (so ceilings do not hide the room), else the top layer
  local start = map:firstEntity("player_start")
  local _, _, _, _, _, z2 = map:bounds()
  self.layer = start and floor(start.z) or z2 or 0
  self.palScroll, self.entScroll = 0, 0
  self.dlg = nil
  self:rebuildEntityTypes()
  self.mode = "edit"
  if self.vw then self:computeViewport(); self:focusMap() end
end

function Editor:isModified() return self.hist.version ~= self.savedVersion or self.paletteModified end

function Editor:flash(text, secs, bad)
  self.notify(text, secs or 3, bad and "error" or nil)
end

function Editor:name() return self.path and (self.path:match("([^/]+)%.lua$") or self.path) or "untitled" end

----------------------------------------------------------------- layout ----

function Editor:layout(x, y, w, h)
  self.x, self.y, self.w, self.h = x, y, w, h
  self:computeViewport()
end

function Editor:computeViewport()
  local lh, cw = self.host.lineHeight, self.host.charWidth
  self.TB = lh + 10
  self.SB = lh + 8
  if self.mode == "play" then
    self.LW, self.RW, self.TBh = 0, 0, 0
  else
    self.LW = 10 * cw + 12
    self.RW = clamp(30 * cw + 12, 100, floor(self.w * 0.42))
    self.TBh = self.TB
  end
  self.vx, self.vy = self.x + self.LW, self.y + self.TBh
  self.vw = max(10, self.w - self.LW - self.RW)
  self.vh = max(10, self.h - self.TBh - self.SB)
end

function Editor:toScreen(wx, wy)
  local c = self.cam
  return self.vx + self.vw / 2 + (wx - c.x) * c.zoom, self.vy + self.vh / 2 - (wy - c.y) * c.zoom
end

function Editor:toWorld(sx, sy)
  local c = self.cam
  return c.x + (sx - self.vx - self.vw / 2) / c.zoom, c.y - (sy - self.vy - self.vh / 2) / c.zoom
end

function Editor:cellAt(sx, sy)
  local wx, wy = self:toWorld(sx, sy)
  return floor(wx), floor(wy), wx, wy
end

-- screen rectangle of the world box x1..x2, y1..y2 (rounded so neighbouring cells never leave seams)
function Editor:worldRect(x1, y1, x2, y2)
  local sx1, sy1 = self:toScreen(x1, y2)
  local sx2, sy2 = self:toScreen(x2, y1)
  local rx, ry = floor(sx1 + 0.5), floor(sy1 + 0.5)
  return rx, ry, floor(sx2 + 0.5) - rx, floor(sy2 + 0.5) - ry
end

function Editor:inViewport(x, y) return inRect(x, y, self.vx, self.vy, self.vw, self.vh) end

function Editor:focusMap()
  local x1, y1, _, x2, y2 = self.map:bounds()
  local c = self.cam
  if x1 then
    c.x, c.y = (x1 + x2 + 1) / 2, (y1 + y2 + 1) / 2
    local spanX, spanY = x2 - x1 + 1 + 4, y2 - y1 + 1 + 4
    c.zoom = clamp(floor(min(self.vw / spanX, self.vh / spanY)), MIN_ZOOM, 48)
  else
    c.x, c.y, c.zoom = 8, 8, 24
  end
end

function Editor:zoomAt(factor, sx, sy)
  local c = self.cam
  local wx, wy = self:toWorld(sx, sy)
  c.zoom = clamp(c.zoom * factor, MIN_ZOOM, MAX_ZOOM)
  -- keep the world point under the cursor where it was
  c.x = wx - (sx - self.vx - self.vw / 2) / c.zoom
  c.y = wy + (sy - self.vy - self.vh / 2) / c.zoom
end

--------------------------------------------------------------- file ops ----

function Editor:pathFor(name) return self.mapDir .. "/" .. sanitize(name) .. ".lua" end

function Editor:listMaps()
  return self.listMapsFn and self.listMapsFn(self.mapDir) or {}
end

function Editor:openPath(path)
  local m, err = Map.load(path)
  if not m then return false, err end
  self:setMap(m, path)
  self:flash("Opened " .. path)
  return true
end

function Editor:save()
  if not self.path then return self:saveAsPrompt() end
  self.map.name = self:name()
  local ok, where = self.map:save(self.path)
  if ok then
    self.savedVersion = self.hist.version
    self.paletteModified = false
    self.sound("save")
    self:flash("Saved " .. tostring(where), 4, false)
  else
    self:flash("Save failed: " .. tostring(where), 6, true)
  end
  return ok
end

function Editor:saveAs(name)
  name = sanitize(name)
  if name == "" then return false end
  local path = self:pathFor(name)
  local function go()
    local old = self.path
    self.path = path
    if not self:save() then self.path = old end
  end
  if path ~= self.path and Map.readFile(path) then
    self:confirm("Overwrite " .. path .. "?", "Overwrite", go)
  else
    go()
  end
  return true
end

function Editor:saveAsPrompt()
  if not self.ask then return end
  self.ask{ label = "Save map as", text = self.path and self:name() or "", onSubmit = function(t) self:saveAs(t) end }
end

function Editor:openPrompt()
  if not self.ask then return end
  self:guard(function()
    local files = self:listMaps()
    if #files == 0 then return self:flash("No maps in " .. self.mapDir .. "/ yet - build one and Ctrl+S", 3, true) end
    self.ask{ label = "Open map", text = "", items = files, onSubmit = function(t, item)
      local name = item or t
      if name and name ~= "" then
        local ok, err = self:openPath(self:pathFor(name))
        if not ok then self:flash("Could not open: " .. tostring(err), 5, true) end
      end
    end }
  end)
end

-- Export: write the saved map into gameDir/NAME.lua, where a game loads it from.
function Editor:exportToGame()
  if not self.path then return self:flash("Save the map first (Ctrl+S); Export copies the saved map", 3, true) end
  if self:isModified() then return self:flash("Unsaved changes: Ctrl+S first, then Export", 3, true) end
  local dest = self.gameDir .. "/" .. sanitize(self:name()) .. ".lua"
  local ok, where = Map.writeFile(dest, self.map:serialize())
  if not ok then return self:flash("Export failed: " .. tostring(where), 6, true) end
  self.sound("save")
  self:flash("Exported -> " .. tostring(where), 5, false)
  if self.onExport then self.onExport(dest) end
  return true
end

function Editor:guard(fn)
  if not self:isModified() then return fn() end
  self:confirm("You have unsaved changes. Discard them?", "Discard", fn)
end

function Editor:newMap()
  self:guard(function()
    self:setMap(Editor.starterMap(self.newPalette), nil)
    self.layer = 1
    self:flash("New map")
  end)
end

function Editor:confirm(text, yes, onYes)
  self:endDrag(true)
  self.modal = { text = text, yes = yes or "Yes", onYes = onYes }
end

function Editor:undo()
  self:endDrag(true)
  if self.hist:undo() then self:fixSelection() else self:flash("Nothing to undo") end
end

function Editor:redo()
  self:endDrag(true)
  if self.hist:redo() then self:fixSelection() else self:flash("Nothing to redo") end
end

----------------------------------------------------------------- palette ----

function Editor:curDef() return self.map.palette[self.cur] end

function Editor:setCur(i)
  local n = #self.map.palette
  if n == 0 then return end
  self.cur = ((i - 1) % n) + 1
  self:scrollPaletteTo(self.cur)
end

function Editor:touchPalette()
  self.paletteModified = true
  self.rev = self.rev + 1
end

-- Add a tile type and select it. Returns its palette index.
function Editor:addBlockType(name, color)
  local base = self:curDef() or { color = Editor.DEFAULT_TILE_COLOR }
  color = color or base.color
  local n = #self.map.palette + 1
  name = trim(name or "")
  if name == "" then name = "Tile " .. n end
  self.map.palette[n] = { name = name, color = { color[1], color[2], color[3] }, solid = true }
  self.cur = n
  self:touchPalette()
  self:scrollPaletteTo(n)
  return n
end

function Editor:newTileDialog()
  local base = self:curDef() or { color = Editor.DEFAULT_TILE_COLOR }
  self:openDialog{
    title = "New tile type", nameLabel = "Tile name", fresh = true, name = "Tile " .. (#self.map.palette + 1),
    color = base.color, okLabel = "Create",
    onOK = function(name, color) self:addBlockType(name, color); self:flash("Created tile type '" .. name .. "'", 2.5) end,
  }
end

function Editor:editTileDialog()
  local def = self:curDef()
  if not def then return end
  self:openDialog{
    title = "Edit tile type", nameLabel = "Tile name", name = def.name, color = def.color, okLabel = "Apply",
    onOK = function(name, color) def.name, def.color = name, color; self:touchPalette() end,
  }
end

function Editor:toggleSolid()
  local def = self:curDef()
  if not def then return end
  def.solid = not (def.solid ~= false)
  self:touchPalette()
end

function Editor:setSky(color)
  self.map.sky = { color[1], color[2], color[3] }
  self.paletteModified = true
end

function Editor:skyDialog()
  self:openDialog{ title = "Sky colour", color = self.map.sky, okLabel = "Apply", onOK = function(_, color) self:setSky(color) end }
end

------------------------------------------------------ name + colour dialog ----
-- One dialog for every "make or edit something with a name and a colour": tile types, entity types, the sky.
--   d.title  d.name (nil = no name field)  d.nameLabel  d.color {r,g,b}  d.okLabel
--   d.onOK(name, color) -> nil, or an error string (the dialog stays open and shows it)

local PRESETS = {
  { 0.55, 0.55, 0.58 }, { 0.85, 0.85, 0.88 }, { 0.30, 0.30, 0.34 }, { 0.10, 0.10, 0.12 },
  { 0.90, 0.30, 0.30 }, { 0.95, 0.55, 0.20 }, { 0.95, 0.82, 0.25 }, { 0.50, 0.80, 0.30 },
  { 0.25, 0.75, 0.45 }, { 0.25, 0.75, 0.85 }, { 0.30, 0.55, 0.95 }, { 0.50, 0.40, 0.90 },
  { 0.80, 0.40, 0.90 }, { 0.95, 0.45, 0.70 }, { 0.55, 0.38, 0.22 }, { 0.45, 0.62, 0.85 },
}
Editor.PRESETS = PRESETS
Editor.DEFAULT_TILE_COLOR = PRESETS[1]

local function hsv2rgb(h, s, v)
  h = (h % 1) * 6
  local i = floor(h)
  local f = h - i
  local p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
  i = i % 6
  if i == 0 then return v, t, p elseif i == 1 then return q, v, p elseif i == 2 then return p, v, t
  elseif i == 3 then return p, q, v elseif i == 4 then return t, p, v else return v, p, q end
end

-- hOld is kept for greys (no hue to recover), so dragging toward grey does not snap the hue to red
local function rgb2hsv(r, g, b, hOld)
  local mx, mn = max(r, g, b), min(r, g, b)
  local dd = mx - mn
  local h = hOld or 0
  if dd > 1e-6 then
    if mx == r then h = ((g - b) / dd) % 6 elseif mx == g then h = (b - r) / dd + 2 else h = (r - g) / dd + 4 end
    h = h / 6
  end
  return h, mx <= 0 and 0 or dd / mx, mx
end
Editor.hsv2rgb, Editor.rgb2hsv = hsv2rgb, rgb2hsv

function Editor:openDialog(dlg)
  self:endDrag(true)
  local c = dlg.color or Editor.DEFAULT_TILE_COLOR
  dlg.color = { c[1], c[2], c[3] }
  dlg.h, dlg.s, dlg.v = rgb2hsv(c[1], c[2], c[3], 0)
  dlg.orig = { c[1], c[2], c[3] }
  self.dlg = dlg
  -- a name is the first thing you want to type; the colour has a sensible start already
  if dlg.name ~= nil and self.ask then self:dlgEditName() end
end

function Editor:dlgSetRGB(r, g, b)
  local dl = self.dlg
  dl.color = { r, g, b }
  dl.h, dl.s, dl.v = rgb2hsv(r, g, b, dl.h)
end

function Editor:dlgSetHSV(h, s, v)
  local dl = self.dlg
  dl.h, dl.s, dl.v = h % 1, clamp(s, 0, 1), clamp(v, 0, 1)
  dl.color = { hsv2rgb(dl.h, dl.s, dl.v) }
end

-- Editing an existing name starts from it. A NEW item's default name ("Tile 2") is only a fallback:
-- the prompt starts empty, so typing replaces it, and an empty Enter keeps it.
function Editor:dlgEditName()
  local dl = self.dlg
  if not (dl and dl.name ~= nil and self.ask) then return end
  local label, text = dl.nameLabel or "Name", dl.name
  if dl.fresh then label, text = label .. "  (Enter keeps '" .. dl.name .. "')", "" end
  self.ask{ label = label, text = text, onSubmit = function(t)
    t = trim(t)
    if t ~= "" then dl.name = t end
  end }
end

function Editor:dlgEditHex()
  local dl = self.dlg
  if not (dl and self.ask) then return end
  self.ask{ label = "Colour (#rrggbb)", text = toHex(dl.color), onSubmit = function(t)
    local r, g, b = parseHex(t)
    if not r then return self:flash("Not a colour: use #rrggbb", 3, true) end
    if self.dlg == dl then self:dlgSetRGB(r, g, b) end
  end }
end

function Editor:dlgAccept()
  local dl = self.dlg
  if not dl then return end
  local name = dl.name ~= nil and trim(dl.name) or nil
  if name == "" then return self:flash("Give it a name first (click the name box)", 3, true) end
  local err = dl.onOK(name, { dl.color[1], dl.color[2], dl.color[3] })
  if err then return self:flash(err, 4, true) end
  self.dlg = nil
end

function Editor:dlgCancel() self.dlg = nil end

-- mouse inside the colour square / hue bar (geometry is stored by drawDialog)
function Editor:dlgPointer(x, y, press)
  local dl, g = self.dlg, self.dlgGeo
  if not (dl and g) then return false end
  if press then
    if inRect(x, y, g.sx, g.sy, g.sq, g.sq) then dl.drag = "sv"
    elseif inRect(x, y, g.hx, g.hy, g.hw, g.sq) then dl.drag = "hue"
    else return false end
  end
  if dl.drag == "sv" then
    self:dlgSetHSV(dl.h, clamp((x - g.sx) / (g.sq - 1), 0, 1), 1 - clamp((y - g.sy) / (g.sq - 1), 0, 1))
  elseif dl.drag == "hue" then
    self:dlgSetHSV(clamp((y - g.hy) / (g.sq - 1), 0, 1) * 0.9999, dl.s, dl.v)
  else
    return false
  end
  return true
end

----------------------------------------------------------- entity types ----
-- Built-in types (opts.entityTypes) + the ones made in the editor (map.entityTypes, saved in the map file).
-- Yours come first in the list.

function Editor:rebuildEntityTypes()
  local list = {}
  for _, t in ipairs(self.map.entityTypes) do
    list[#list + 1] = { name = t.name, color = { t.color[1], t.color[2], t.color[3] }, size = { 0.8, 0.8, 0.8 },
      group = "Yours", props = {}, custom = true }
  end
  for _, def in ipairs(self.builtinTypes) do list[#list + 1] = def end
  self.entityTypes, self.entityIndex = list, Entities.index(list)
  if not self.entityIndex[self.entityType] then self.entityType = list[1] and list[1].name end
end

local function customRecord(self, name)
  for _, t in ipairs(self.map.entityTypes) do if t.name == name then return t end end
end

function Editor:entityTypeInUse(name)
  local n = 0
  for _, e in ipairs(self.map.entities) do if e.type == name then n = n + 1 end end
  return n
end

-- core of "+ New Entity": returns true, or nil + the reason
function Editor:addEntityType(name, color)
  name = trim(name)
  if name == "" then return nil, "Give the entity a name" end
  if self.entityIndex[name] then return nil, "There is already an entity called '" .. name .. "'" end
  color = color or PRESETS[(#self.map.entityTypes % #PRESETS) + 1]
  self.map.entityTypes[#self.map.entityTypes + 1] = { name = name, color = { color[1], color[2], color[3] } }
  self:rebuildEntityTypes()
  self.entityType = name
  self.entScroll = 0
  self:touchPalette()
  return true
end

function Editor:newEntityDialog()
  local n, name = #self.map.entityTypes + 1, nil
  repeat name = "Entity " .. n; n = n + 1 until not self.entityIndex[name]
  self:openDialog{
    title = "New entity", nameLabel = "Entity name", fresh = true, name = name,
    color = PRESETS[(#self.map.entityTypes % #PRESETS) + 1], okLabel = "Create",
    onOK = function(nm, color)
      local ok, err = self:addEntityType(nm, color)
      if not ok then return err end
      self:setTool("entity")
      self:flash("Created '" .. nm .. "'. Click the grid to place it.", 3.5)
    end,
  }
end

function Editor:editEntityTypeDialog()
  local rec = customRecord(self, self.entityType)
  if not rec then return self:flash("Only entities you made can be edited", 3, true) end
  local old = rec.name
  self:openDialog{
    title = "Edit entity", nameLabel = "Entity name", name = rec.name, color = rec.color, okLabel = "Apply",
    onOK = function(nm, color)
      if nm ~= old and self.entityIndex[nm] then return "There is already an entity called '" .. nm .. "'" end
      rec.name, rec.color = nm, { color[1], color[2], color[3] }
      if nm ~= old then for _, e in ipairs(self.map.entities) do if e.type == old then e.type = nm end end end
      self:rebuildEntityTypes()
      self.entityType = nm
      self:touchPalette()
    end,
  }
end

function Editor:deleteEntityType()
  local rec = customRecord(self, self.entityType)
  if not rec then return self:flash("Only entities you made can be deleted", 3, true) end
  local used = self:entityTypeInUse(rec.name)
  if used > 0 then
    return self:flash(("%d '%s' placed on the map - delete those first"):format(used, rec.name), 4, true)
  end
  for i, t in ipairs(self.map.entityTypes) do if t == rec then table.remove(self.map.entityTypes, i); break end end
  self:rebuildEntityTypes()
  self:touchPalette()
  self.sound("delete")
  self:flash("Deleted entity type '" .. rec.name .. "'")
end

----------------------------------------------------------------- entities ----

function Editor:fixSelection()
  if not self.sel then return end
  for _, e in ipairs(self.map.entities) do if e == self.sel then return end end
  self.sel = nil
end

function Editor:entityBox(e)
  local def = self.entityIndex[e.type]
  local w, d, h = Entities.size(def, e)
  return w, d, h, def
end

-- is world point (wx,wy) on entity e? (box grown a little so tiny ones stay clickable)
function Editor:entityHit(e, wx, wy)
  local w, d = self:entityBox(e)
  local padW, padD = max(w, 0.6), max(d, 0.6)
  return abs(wx - e.x) <= padW / 2 and abs(wy - e.y) <= padD / 2, padW * padD
end

function Editor:entityAt(wx, wy)
  local best, bestArea
  for i = #self.map.entities, 1, -1 do
    local e = self.map.entities[i]
    local hit, area = self:entityHit(e, wx, wy)
    if hit and (not best or area < bestArea) then best, bestArea = e, area end
  end
  return best
end

function Editor:placeEntity(wx, wy, free)
  local def = self.entityIndex[self.entityType]
  if not def then return end
  local x, y
  if free then x, y = snap(wx, 0.05), snap(wy, 0.05) else x, y = floor(wx) + 0.5, floor(wy) + 0.5 end
  self.hist:run(function()
    if def.unique then
      local ex = self.map:firstEntity(def.name)
      if ex then
        self.map:setEntityField(ex, "x", x); self.map:setEntityField(ex, "y", y); self.map:setEntityField(ex, "z", self.layer)
        self.sel = ex
        return
      end
    end
    self.sel = self.map:addEntity{ type = def.name, name = "", x = x, y = y, z = self.layer, yaw = 0,
      props = Entities.newProps(def) }
  end)
end

function Editor:deleteSelected()
  local e = self.sel
  if not e then return end
  self.hist:run(function() self.map:removeEntity(e) end)
  self.sel = nil
  self.sound("delete")
end

function Editor:duplicateSelected()
  local e = self.sel
  if not e then return end
  local def = self.entityIndex[e.type]
  if def and def.unique then return self:flash("Only one " .. e.type .. " allowed per map", 3, true) end
  local props = {}
  for k, v in pairs(e.props) do props[k] = v end
  self.hist:run(function()
    self.sel = self.map:addEntity{ type = e.type, name = e.name, x = e.x + 1, y = e.y, z = e.z, yaw = e.yaw, props = props }
  end)
end

function Editor:rotateSelected(deg)
  local e = self.sel
  if not e then return end
  self.hist:run(function() self.map:setEntityField(e, "yaw", ((e.yaw or 0) + deg) % 360) end)
end

function Editor:setField(e, key, value) self.hist:run(function() self.map:setEntityField(e, key, value) end) end
function Editor:setProp(e, key, value) self.hist:run(function() self.map:setEntityProp(e, key, value) end) end

-- click on an inspector row
function Editor:editEntityField(e, key, kind)
  if not self.ask then return end
  self.ask{ label = key, text = tostring(e[key] or ""), onSubmit = function(t)
    if kind == "number" then
      local v = tonumber(t)
      if not v or v ~= v or v == math.huge or v == -math.huge then return self:flash(key .. " must be a finite number", 3, true) end
      self:setField(e, key, v)
    else
      self:setField(e, key, t)
    end
  end }
end

function Editor:editEntityProp(e, pd)
  local cur = e.props[pd.name]
  if cur == nil then cur = pd.default end
  if pd.kind == "bool" then return self:setProp(e, pd.name, not cur) end
  if pd.kind == "choice" and pd.options and #pd.options > 0 then
    local at = 0
    for i, o in ipairs(pd.options) do if o == cur then at = i end end
    return self:setProp(e, pd.name, pd.options[at % #pd.options + 1])
  end
  if not self.ask then return end
  self.ask{ label = pd.name, text = tostring(cur == nil and "" or cur), onSubmit = function(t)
    if pd.kind == "number" then
      local v = tonumber(t)
      if not v or v ~= v or v == math.huge or v == -math.huge then return self:flash(pd.name .. " must be a finite number", 3, true) end
      self:setProp(e, pd.name, v)
    else
      self:setProp(e, pd.name, t)
    end
  end }
end

----------------------------------------------------------- block editing ----

function Editor:setBlock(x, y, id) return self.map:set(x, y, self.layer, id) end

-- topmost block under a cell at or below the current layer (for Pick)
function Editor:blockAt(x, y)
  for z = self.layer, self.layer - DEPTH, -1 do
    local id = self.map:get(x, y, z)
    if id ~= 0 then return id, z end
  end
  return 0
end

-- integer cells on the line between two cells (so fast drags leave no gaps)
local function lineCells(x0, y0, x1, y1, fn)
  local dx, dy = abs(x1 - x0), abs(y1 - y0)
  local sx, sy = x0 < x1 and 1 or -1, y0 < y1 and 1 or -1
  local err = dx - dy
  while true do
    fn(x0, y0)
    if x0 == x1 and y0 == y1 then break end
    local e2 = 2 * err
    if e2 > -dy then err = err - dy; x0 = x0 + sx end
    if e2 < dx then err = err + dx; y0 = y0 + sy end
  end
end

function Editor:strokeCell(dr, x, y)
  if self.tool == "paint" then
    if dr.button == 1 and self.map:get(x, y, self.layer) ~= 0 then self:setBlock(x, y, self.cur) end
  else
    self:setBlock(x, y, dr.button == 1 and self.cur or 0)
  end
end

function Editor:applyBox(dr)
  local x1, x2 = min(dr.x1, dr.x2), max(dr.x1, dr.x2)
  local y1, y2 = min(dr.y1, dr.y2), max(dr.y1, dr.y2)
  if (x2 - x1 + 1) * (y2 - y1 + 1) > MAX_BOX then return self:flash("Box too large", 3, true) end
  local id = dr.button == 1 and self.cur or 0
  self.hist:run(function() self.map:fillBox(x1, y1, self.layer, x2, y2, self.layer, id) end)
end

function Editor:floodFill(x, y, id)
  local z = self.layer
  local target = self.map:get(x, y, z)
  if target == id then return end
  local bx1, by1, _, bx2, by2 = self.map:bounds()
  bx1, by1 = min(bx1 or x, x) - 2, min(by1 or y, y) - 2
  bx2, by2 = max(bx2 or x, x) + 2, max(by2 or y, y) + 2
  if not self.map:bounds() then bx1, by1, bx2, by2 = x - 16, y - 16, x + 16, y + 16 end
  local seen, queue, head, n = { [cellKey(x, y)] = true }, { x, y }, 1, 0
  self.hist:begin()
  while head <= #queue do
    local cx, cy = queue[head], queue[head + 1]
    head = head + 2
    self.map:set(cx, cy, z, id)
    n = n + 1
    if n > FILL_CAP then
      self.hist:cancel()
      return self:flash("Fill region too large / open - nothing changed", 4, true)
    end
    for _, o in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
      local nx, ny = cx + o[1], cy + o[2]
      if nx >= bx1 and nx <= bx2 and ny >= by1 and ny <= by2 then
        local k = cellKey(nx, ny)
        if not seen[k] and self.map:get(nx, ny, z) == target then
          seen[k] = true
          queue[#queue + 1], queue[#queue + 2] = nx, ny
        end
      end
    end
  end
  self.hist:commit()
end

function Editor:endDrag(cancel)
  local dr = self.drag
  if not dr then return end
  self.drag = nil
  if dr.kind == "box" then
    if not cancel then self:applyBox(dr) end
  elseif dr.kind == "move" then
    local e = dr.e
    local nx, ny = e.x, e.y
    e.x, e.y = dr.ox, dr.oy
    if not cancel and (nx ~= dr.ox or ny ~= dr.oy) then
      self.hist:run(function()
        self.map:setEntityField(e, "x", nx); self.map:setEntityField(e, "y", ny)
      end)
    end
  elseif dr.hist then
    if cancel then self.hist:cancel() else self.hist:commit() end
  end
end

function Editor:setTool(id)
  if not TOOL_BY_ID[id] or id == self.tool then return end
  self:endDrag(true)
  self.tool = id
end

function Editor:setLayer(z)
  self.layer = clamp(z, -200, 200)
end

---------------------------------------------------------------- play-test ----

function Editor:startPlay()
  self:endDrag(true)
  local s = self.map:firstEntity("player_start")
  local x, y, z, yaw
  if s then x, y, z, yaw = s.x, s.y, s.z, s.yaw or 0
  else
    local wx, wy = self:toWorld(self.vx + self.vw / 2, self.vy + self.vh / 2)
    x, y, z, yaw = floor(wx) + 0.5, floor(wy) + 0.5, self.layer, 0
  end
  self.player = { x = x, y = y, z = z, yaw = yaw }
  self.editLayer, self.editCam = self.layer, { x = self.cam.x, y = self.cam.y, zoom = self.cam.zoom }
  self.mode = "play"
  self.layer = floor(z + 1.79)
  self.cam.x, self.cam.y = x, y
  self.cam.zoom = max(self.cam.zoom, 20)
  self:computeViewport()
  self:flash("Play-test: WASD / arrows move, Shift runs, Esc or F5 returns to the editor", 3)
end

function Editor:stopPlay()
  if self.mode ~= "play" then return end
  self.mode = "edit"
  self.layer = self.editLayer or self.layer
  if self.editCam then self.cam.x, self.cam.y, self.cam.zoom = self.editCam.x, self.editCam.y, self.editCam.zoom end
  self.player = nil
  self:computeViewport()
end

local PLAYER_R = 0.3

function Editor:updatePlay(dt)
  local p = self.player
  local down = self.isDown
  local mx = (down("d", "right") and 1 or 0) - (down("a", "left") and 1 or 0)
  local my = (down("w", "up") and 1 or 0) - (down("s", "down") and 1 or 0)
  if mx == 0 and my == 0 then return end
  local len = math.sqrt(mx * mx + my * my)
  local speed = (down("lshift", "rshift") and 7 or 4) * dt
  local dx, dy = mx / len * speed, my / len * speed
  p.yaw = math.deg(math.atan2 and math.atan2(my, mx) or math.atan(my, mx))
  local m = self.map
  local function free(x, y) return not m:boxHitsSolid(x - PLAYER_R, y - PLAYER_R, p.z, x + PLAYER_R, y + PLAYER_R, p.z + 1.8) end
  if free(p.x + dx, p.y) then p.x = p.x + dx end
  if free(p.x, p.y + dy) then p.y = p.y + dy end
  self.cam.x, self.cam.y = p.x, p.y
end

------------------------------------------------------------------- update ----

local PAN_KEYS = { w = { 0, 1 }, s = { 0, -1 }, a = { -1, 0 }, d = { 1, 0 },
                   up = { 0, 1 }, down = { 0, -1 }, left = { -1, 0 }, right = { 1, 0 } }

function Editor:update(dt)
  if self.mode == "play" then return self:updatePlay(dt) end
  if self.blocked() or self.modal or self.help or self.dlg then return end
  local down = self.isDown
  if down("lctrl", "rctrl", "lalt", "ralt") or ((rawget(_G, "love") and love.system and love.system.getOS and love.system.getOS() == "OS X") and down("lgui", "rgui")) then return end
  local dx, dy = 0, 0
  for k, v in pairs(PAN_KEYS) do
    if down(k) then dx, dy = dx + v[1], dy + v[2] end
  end
  if dx ~= 0 or dy ~= 0 then
    local speed = (down("lshift", "rshift") and 1000 or 420) * dt / self.cam.zoom   -- cells; ~constant on screen
    self.cam.x = self.cam.x + dx * speed
    self.cam.y = self.cam.y + dy * speed
  end
end

-------------------------------------------------------------------- input ----

local TOOL_KEYS = {}
for _, t in ipairs(Editor.TOOLS) do TOOL_KEYS[t.key] = t.id end

function Editor:keypressed(key, scancode, isrepeat, mods)
  mods = mods or {}
  if self.dlg then
    if key == "return" or key == "kpenter" then self:dlgAccept()
    elseif key == "escape" then self:dlgCancel() end
    return
  end
  if self.modal then
    if key == "return" or key == "kpenter" or key == "y" then
      local m = self.modal; self.modal = nil; m.onYes()
    elseif key == "escape" or key == "n" then
      self.modal = nil
    end
    return
  end
  if self.help then self.help = false; return end
  if self.mode == "play" then
    if (key == "escape" or key == "f5") and not isrepeat then self:stopPlay() end
    return
  end

  if mods.ctrl then
    if key == "s" then if mods.shift then self:saveAsPrompt() else self:save() end
    elseif key == "o" then self:openPrompt()
    elseif key == "n" then self:newMap()
    elseif key == "g" then self:exportToGame()
    elseif key == "z" then if mods.shift then self:redo() else self:undo() end
    elseif key == "y" then self:redo()
    elseif key == "d" then self:duplicateSelected()
    end
    return
  end

  local tool = TOOL_KEYS[key] or TOOL_KEYS[key:match("^kp(%d)$") or ""]
  if tool then return self:setTool(tool) end

  if key == "q" or key == "[" or key == "pagedown" then self:setLayer(self.layer - 1)
  elseif key == "e" or key == "]" or key == "pageup" then self:setLayer(self.layer + 1)
  elseif key == "," then self:setCur(self.cur - 1)
  elseif key == "." then self:setCur(self.cur + 1)
  elseif key == "g" then self.showGrid = not self.showGrid
  elseif key == "l" then self.isolate = not self.isolate
  elseif key == "i" then
    local x, y = self:cellAt(self.mx, self.my)
    self:pickAt(x, y)
  elseif key == "f" or key == "home" then
    if self.sel and key == "f" then self.cam.x, self.cam.y = self.sel.x, self.sel.y else self:focusMap() end
  elseif key == "r" then self:rotateSelected(mods.shift and -90 or 90)
  elseif key == "delete" or key == "x" or key == "backspace" then self:deleteSelected()
  elseif key == "f5" and not isrepeat then self:startPlay()
  elseif key == "f1" then self.help = true
  elseif key == "escape" then
    if self.drag then self:endDrag(true) else self.sel = nil end
  elseif key == "=" or key == "kp+" then self:zoomAt(1.25, self.vx + self.vw / 2, self.vy + self.vh / 2)
  elseif key == "-" or key == "kp-" then self:zoomAt(1 / 1.25, self.vx + self.vw / 2, self.vy + self.vh / 2)
  end
end

function Editor:pickAt(x, y)
  local id = self:blockAt(x, y)
  if id ~= 0 then self:setCur(id); self:flash("Picked " .. (self.map.palette[id] and self.map.palette[id].name or id))
  else self:flash("Nothing to pick there") end
end

function Editor:mousepressed(x, y, button)
  self.mx, self.my = x, y
  if self.dlg and button == 1 and self:dlgPointer(x, y, true) then return end
  local locked = self.modal or self.dlg
  for i = #self.hits, 1, -1 do
    local h = self.hits[i]
    if inRect(x, y, h.x, h.y, h.w, h.h) then
      if not locked or h.modal then
        if h.click then h.click(button) end
        return
      end
    end
  end
  if self.dlg then return end
  if self.modal or self.help then self.help = false; return end
  if self.mode == "play" or not self:inViewport(x, y) then return end

  if button == 3 or (button == 1 and self.isDown("space")) then
    self.pan = { sx = x, sy = y, cx = self.cam.x, cy = self.cam.y }
    return
  end
  if button ~= 1 and button ~= 2 then return end

  local cx, cy, wx, wy = self:cellAt(x, y)
  local tool = self.tool
  if tool == "pencil" or tool == "paint" then
    self.hist:begin()
    self.drag = { kind = "paint", button = button, hist = true, lx = cx, ly = cy }
    self:strokeCell(self.drag, cx, cy)
  elseif tool == "box" then
    self.drag = { kind = "box", button = button, x1 = cx, y1 = cy, x2 = cx, y2 = cy }
  elseif tool == "fill" then
    self:floodFill(cx, cy, button == 1 and self.cur or 0)
  elseif tool == "pick" then
    self:pickAt(cx, cy)
  elseif tool == "entity" or tool == "select" then
    local e = self:entityAt(wx, wy)
    if button == 2 then
      if e and tool == "entity" then self.sel = e; self:deleteSelected() end
    elseif e then
      self.sel = e
      self.drag = { kind = "move", e = e, ox = e.x, oy = e.y, gx = wx - e.x, gy = wy - e.y }
    elseif tool == "entity" then
      self:placeEntity(wx, wy, self.isDown("lshift", "rshift"))
    else
      self.sel = nil
    end
  end
end

function Editor:mousemoved(x, y)
  self.mx, self.my = x, y
  if self.dlg then
    if self.dlg.drag then self:dlgPointer(x, y, false) end
    return
  end
  if self.pan then
    local p, z = self.pan, self.cam.zoom
    self.cam.x = p.cx - (x - p.sx) / z
    self.cam.y = p.cy + (y - p.sy) / z
    return
  end
  local dr = self.drag
  if not dr then return end
  local cx, cy, wx, wy = self:cellAt(x, y)
  if dr.kind == "paint" then
    if cx ~= dr.lx or cy ~= dr.ly then
      lineCells(dr.lx, dr.ly, cx, cy, function(px, py) self:strokeCell(dr, px, py) end)
      dr.lx, dr.ly = cx, cy
    end
  elseif dr.kind == "box" then
    dr.x2, dr.y2 = cx, cy
  elseif dr.kind == "move" then
    local free = self.isDown("lshift", "rshift")
    local step = free and 0.05 or 0.5
    dr.e.x, dr.e.y = snap(wx - dr.gx, step), snap(wy - dr.gy, step)
  end
end

function Editor:mousereleased(x, y, button)
  if self.dlg then self.dlg.drag = nil; return end
  if self.pan and (button == 3 or button == 1) then self.pan = nil; return end
  if self.drag and button == self.drag.button then self:endDrag(false)
  elseif self.drag and self.drag.kind == "move" and button == 1 then self:endDrag(false) end
end

function Editor:wheelmoved(dx, dy)
  if dy == 0 or self.dlg then return end
  local x, y = self.mx, self.my
  for _, h in ipairs(self.hits) do
    if h.scroll and inRect(x, y, h.x, h.y, h.w, h.h) then return h.scroll(-dy) end
  end
  if not self:inViewport(x, y) or self.mode == "play" then return end
  local down = self.isDown
  if down("lshift", "rshift") then self:setLayer(self.layer + (dy > 0 and 1 or -1))
  elseif down("lctrl", "rctrl") then self:setCur(self.cur + (dy > 0 and -1 or 1))
  else self:zoomAt(1.18 ^ dy, x, y) end
end

----------------------------------------------------------------- drawing ----

function Editor:refresh()
  if next(self.map.dirty) then self.map.dirty = {}; self.rev = self.rev + 1 end
  local key = self.rev .. ":" .. self.layer .. ":" .. tostring(self.isolate)
  if key == self.topKey then return end
  self.topKey = key
  local top, keys, topZ = {}, {}, {}
  local layer, depth = self.layer, self.isolate and 0 or DEPTH
  local lo = layer - depth
  local CS = Map.CHUNK
  local CS2 = CS * CS
  for _, c in pairs(self.map.chunks) do
    local oz = c.cz * CS
    if oz <= layer and oz + CS - 1 >= lo then
      local ox, oy = c.cx * CS, c.cy * CS
      for idx, id in pairs(c.data) do
        local z = oz + floor(idx / CS2)
        if z <= layer and z >= lo then
          local x, y = ox + idx % CS, oy + floor(idx / CS) % CS
          local k = cellKey(x, y)
          local tz = topZ[k]
          if not tz then keys[#keys + 1] = k end
          if not tz or z > tz then topZ[k] = z; top[k] = id end
        end
      end
    end
  end
  self.top, self.topKeys, self.topZ = top, keys, topZ
end

-- one scratch colour: the only caller hands it straight to d.rect, which reads it at once (no table per block per frame)
local shadeScratch = { 0, 0, 0, 1 }
local function shaded(c, k, a)
  local t = shadeScratch
  t[1], t[2], t[3], t[4] = c[1] * k, c[2] * k, c[3] * k, a or 1
  return t
end

function Editor:addHit(x, y, w, h, click, extra)
  local hit = { x = x, y = y, w = w, h = h, click = click }
  if extra then for k, v in pairs(extra) do hit[k] = v end end
  self.hits[#self.hits + 1] = hit
  if hit.hint and inRect(self.mx, self.my, x, y, w, h) then self.hint = hit.hint end
  return hit
end

function Editor:button(x, y, w, h, label, click, opts)
  opts = opts or {}
  local d = self.d
  local hover = inRect(self.mx, self.my, x, y, w, h)
  local bg
  if opts.active then bg = T.active
  elseif opts.primary then bg = hover and T.primaryHover or T.primary
  else bg = hover and T.hover or T.button end
  d.rect(x, y, w, h, bg)
  local col = opts.disabled and T.dim or T.text
  local ty = y + floor((h - self.host.lineHeight) / 2)
  if opts.left then
    d.text(label, x + 8, ty, col)
    if opts.keyLabel then d.text(opts.keyLabel, x + w - self.tw(opts.keyLabel) - 7, ty, T.dim) end
  else
    d.text(label, x + floor((w - self.tw(label)) / 2), ty, col)
  end
  self:addHit(x, y, w, h, (not opts.disabled) and click or nil, { hint = opts.hint, modal = opts.modal })
end

local function fit(self, s, px)
  local cw = self.host.charWidth
  local n = floor(px / cw)
  if #s <= n then return s end
  return s:sub(1, max(0, n - 1)) .. "~"
end

function Editor:drawWorld()
  local d, c = self.d, self.cam
  local vx, vy, vw, vh = self.vx, self.vy, self.vw, self.vh
  d.rect(vx, vy, vw, vh, T.bg)
  d.clip(vx, vy, vw, vh)
  self:refresh()

  local zoom = c.zoom
  local wx1, wy2 = self:toWorld(vx, vy)
  local wx2, wy1 = self:toWorld(vx + vw, vy + vh)
  local xmin, xmax, ymin, ymax = floor(wx1) - 1, ceil(wx2) + 1, floor(wy1) - 1, ceil(wy2) + 1

  -- blocks (top-most one per cell, darker the deeper it is below the current layer)
  local pal, top, topZ = self.map.palette, self.top, self.topZ
  local layer = self.layer
  for _, k in ipairs(self.topKeys) do
    local x, y = k % KEY_W - 8192, floor(k / KEY_W) - 8192
    if x >= xmin and x <= xmax and y >= ymin and y <= ymax then
      local def = pal[top[k]]
      local col = def and def.color or { 1, 0, 1 }
      local depth = layer - topZ[k]
      local rx, ry, rw, rh = self:worldRect(x, y, x + 1, y + 1)
      d.rect(rx, ry, rw, rh, shaded(col, depth == 0 and 1 or max(0.3, 1 - 0.14 * depth), def and def.alpha or 1))
    end
  end

  -- grid + axes
  if self.showGrid and zoom >= 5 then
    local step = zoom >= 10 and 1 or 4
    for x = floor(xmin / step) * step, xmax, step do
      local rx = self:worldRect(x, 0, x, 0)
      d.rect(rx, vy, 1, vh, (x % 16 == 0) and T.gridB or T.gridA)
    end
    for y = floor(ymin / step) * step, ymax, step do
      local _, ry = self:worldRect(0, y, 0, y)
      d.rect(vx, ry, vw, 1, (y % 16 == 0) and T.gridB or T.gridA)
    end
  end
  local ax, ay = self:toScreen(0, 0)
  d.rect(floor(ax), vy, 1, vh, T.axis)
  d.rect(vx, floor(ay), vw, 1, T.axis)

  self:drawRoutes()
  self:drawEntities()
  if self.mode == "edit" then self:drawCursor() else self:drawPlayer() end
  d.unclip()
end

function Editor:drawRoutes()
  local routes = Routes.collect(self.map.entities)
  local d = self.d
  for key, r in pairs(routes) do
    local cr, cg, cb = Routes.color(key)
    local col = { cr, cg, cb, 0.9 }
    local n = #r.points
    if n > 1 then
      for i = 1, n do
        local a, b = r.points[i], r.points[i % n + 1]
        if n > 2 or i == 1 then
          local x1, y1 = self:toScreen(a.x, a.y)
          local x2, y2 = self:toScreen(b.x, b.y)
          d.line(x1, y1, x2, y2, col, 2)
        end
      end
    end
    if self.cam.zoom >= 14 then
      for i, p in ipairs(r.points) do
        local sx, sy = self:toScreen(p.x, p.y)
        d.text(tostring(i), sx + 4, sy - self.host.lineHeight - 2, col)
      end
    end
  end
end

function Editor:drawEntities()
  local d = self.d
  local lh = self.host.lineHeight
  for _, e in ipairs(self.map.entities) do
    local w, dd, h, def = self:entityBox(e)
    local col = def and def.color or { 0.8, 0.8, 0.8 }
    local here = self.layer >= floor(e.z) and self.layer < e.z + h
    local rx, ry, rw, rh = self:worldRect(e.x - w / 2, e.y - dd / 2, e.x + w / 2, e.y + dd / 2)
    rw, rh = max(rw, 4), max(rh, 4)
    d.rect(rx, ry, rw, rh, { col[1], col[2], col[3], here and 0.55 or 0.16 })
    d.frame(rx, ry, rw, rh, { col[1], col[2], col[3], here and 1 or 0.4 }, 1)
    local cx, cy = self:toScreen(e.x, e.y)
    local yaw = rad(e.yaw or 0)
    local len = max(rw, rh) * 0.5 + 3
    d.line(cx, cy, cx + cos(yaw) * len, cy - sin(yaw) * len, { 1, 1, 1, here and 0.9 or 0.35 }, 2)
    if rw >= 3 * self.host.charWidth and rh >= lh then
      d.text(fit(self, e.name ~= "" and e.name or e.type, rw - 2), rx + 2, ry + floor((rh - lh) / 2), { 1, 1, 1, here and 1 or 0.4 })
    end
    if e == self.sel then d.frame(rx - 2, ry - 2, rw + 4, rh + 4, { 1, 1, 1, 1 }, 2) end
  end
end

function Editor:drawPlayer()
  local p, d = self.player, self.d
  if not p then return end
  local rx, ry, rw, rh = self:worldRect(p.x - PLAYER_R, p.y - PLAYER_R, p.x + PLAYER_R, p.y + PLAYER_R)
  d.rect(rx, ry, rw, rh, { 0.3, 1, 0.45, 1 })
  d.frame(rx, ry, rw, rh, { 0, 0, 0, 1 }, 1)
  local cx, cy = self:toScreen(p.x, p.y)
  local yaw = rad(p.yaw)
  d.line(cx, cy, cx + cos(yaw) * rw, cy - sin(yaw) * rw, { 1, 1, 1, 1 }, 2)
end

function Editor:drawCursor()
  local d = self.d
  local dr = self.drag
  if dr and dr.kind == "box" then
    local x1, x2 = min(dr.x1, dr.x2), max(dr.x1, dr.x2)
    local y1, y2 = min(dr.y1, dr.y2), max(dr.y1, dr.y2)
    local rx, ry, rw, rh = self:worldRect(x1, y1, x2 + 1, y2 + 1)
    local col = dr.button == 1 and (self:curDef() and self:curDef().color) or { 0.9, 0.3, 0.3 }
    d.rect(rx, ry, rw, rh, { col[1], col[2], col[3], 0.45 })
    d.frame(rx, ry, rw, rh, { 1, 1, 1, 0.9 }, 1)
    return
  end
  if self.dlg or self.modal or self.pan or not self:inViewport(self.mx, self.my) or self:overPanel(self.mx, self.my) then return end
  local cx, cy = self:cellAt(self.mx, self.my)
  local rx, ry, rw, rh = self:worldRect(cx, cy, cx + 1, cy + 1)
  local tool = self.tool
  if tool == "pencil" or tool == "box" or tool == "fill" then
    local def = self:curDef()
    if def then d.rect(rx, ry, rw, rh, { def.color[1], def.color[2], def.color[3], 0.5 }) end
  end
  d.frame(rx, ry, rw, rh, { 1, 1, 1, 0.9 }, 1)
end

function Editor:overPanel(x, y)
  for i = #self.hits, 1, -1 do
    local h = self.hits[i]
    if h.block and inRect(x, y, h.x, h.y, h.w, h.h) then return true end
  end
  return false
end

----------------------------------------------------------------- panels ----

local function section(self, x, y, w, label)
  local d, lh = self.d, self.host.lineHeight
  d.text(label, x + 8, y, T.dim)
  d.rect(x + 8 + self.tw(label) + 8, y + floor(lh / 2), max(0, w - 16 - self.tw(label) - 8), 1, T.border)
  return y + lh + 6
end

function Editor:drawToolbar()
  local d, lh = self.d, self.host.lineHeight
  local x0, y0, w, h = self.x, self.y, self.w, self.TB
  d.rect(x0, y0, w, h, T.header)
  d.rect(x0, y0 + h - 1, w, 1, T.border)
  self:addHit(x0, y0, w, h, nil, { block = true })
  local bx, by, bh = x0 + 6, y0 + 4, h - 9
  local function btn(label, click, opts)
    local bw = self.tw(label) + 16
    if bx + bw > x0 + w - 4 then return end
    self:button(bx, by, bw, bh, label, click, opts)
    bx = bx + bw + 3
  end
  local function gap()
    bx = bx + 5
    d.rect(bx, by + 3, 1, bh - 6, T.border)
    bx = bx + 7
  end
  btn("New", function() self:newMap() end, { hint = "New map (Ctrl+N)" })
  btn("Open", function() self:openPrompt() end, { hint = "Open a map (Ctrl+O)" })
  btn("Save", function() self:save() end, { hint = "Save (Ctrl+S)", primary = self:isModified() })
  btn("Save As", function() self:saveAsPrompt() end, { hint = "Save as (Ctrl+Shift+S)" })
  btn("Export", function() self:exportToGame() end, { hint = "Copy the saved map into " .. self.gameDir .. "/ (Ctrl+G)" })
  gap()
  btn("Undo", function() self:undo() end, { hint = "Undo (Ctrl+Z)", disabled = #self.hist.undoStack == 0 })
  btn("Redo", function() self:redo() end, { hint = "Redo (Ctrl+Y)", disabled = #self.hist.redoStack == 0 })
  gap()
  btn("Grid", function() self.showGrid = not self.showGrid end, { active = self.showGrid, hint = "Toggle grid (G)" })
  btn("Layers below", function() self.isolate = not self.isolate end, { active = not self.isolate,
    hint = "Show the layers under this one, darkened (L toggles)" })
  gap()
  btn("Play", function() self:startPlay() end, { hint = "Play-test in 2D (F5)" })
  btn("Help", function() self.help = true end, { hint = "Shortcut list (F1)" })

  -- layer control, right-aligned
  local label = "Layer " .. self.layer
  local lw = self.tw(label) + 16
  local rx = x0 + w - lw - 2 * (lh + 10) - 14
  if rx > bx then
    self:button(rx, by, lh + 10, bh, "-", function() self:setLayer(self.layer - 1) end, { hint = "Layer down (Q)" })
    d.text(label, rx + lh + 10 + 8, by + floor((bh - lh) / 2), T.accent)
    self:button(rx + lh + 10 + lw, by, lh + 10, bh, "+", function() self:setLayer(self.layer + 1) end, { hint = "Layer up (E)" })
  end
end

function Editor:drawToolColumn()
  local d, lh = self.d, self.host.lineHeight
  local x0, y0, w = self.x, self.y + self.TBh, self.LW
  local h = self.h - self.TBh - self.SB
  d.rect(x0, y0, w, h, T.panel)
  d.rect(x0 + w - 1, y0, 1, h, T.border)
  self:addHit(x0, y0, w, h, nil, { block = true })
  local by = section(self, x0, y0 + 6, w, "TOOLS")
  local bh = lh + 8
  for _, t in ipairs(Editor.TOOLS) do
    self:button(x0 + 5, by, w - 11, bh, t.label, function() self:setTool(t.id) end,
      { active = self.tool == t.id, hint = t.hint, left = true, keyLabel = t.key })
    by = by + bh + 3
  end
  -- what a click will place right now
  by = section(self, x0, by + 8, w, ENTITY_TOOLS[self.tool] and "ENTITY" or "TILE")
  local def, col, alpha
  if ENTITY_TOOLS[self.tool] then def = self.entityIndex[self.entityType]; col = def and def.color
  else def = self:curDef(); col = def and def.color; alpha = def and def.alpha end
  if def then
    d.rect(x0 + 8, by, w - 17, 26, { col[1], col[2], col[3], alpha or 1 })
    d.frame(x0 + 8, by, w - 17, 26, { 0, 0, 0, 0.6 }, 1)
    d.text(fit(self, def.name, w - 16), x0 + 8, by + 30, T.text)
  end
end

function Editor:scrollPaletteTo(i)
  self.palScroll = clamp(self.palScroll, i - (self.palVisible or 6), i - 1)
end

-- generic scrolling list; returns nothing. rows = array of { label, color, active, onClick, dim }
function Editor:drawList(x, y, w, h, rows, scrollKey)
  local d, lh = self.d, self.host.lineHeight
  local rowH = lh + 6
  local visible = max(1, floor(h / rowH))
  local maxScroll = max(0, #rows - visible)
  self[scrollKey] = clamp(self[scrollKey], 0, maxScroll)
  if scrollKey == "palScroll" then self.palVisible = visible end
  d.rect(x, y, w, h, T.header)
  d.clip(x, y, w, h)
  for i = 1, visible do
    local r = rows[i + self[scrollKey]]
    if not r then break end
    local ry = y + (i - 1) * rowH
    local hover = inRect(self.mx, self.my, x, ry, w, rowH)
    if r.active then d.rect(x, ry, w, rowH, T.active) elseif hover then d.rect(x, ry, w, rowH, T.hover) end
    local tx = x + 6
    if r.color then
      local sz = rowH - 6
      d.rect(x + 5, ry + 3, sz, sz, { r.color[1], r.color[2], r.color[3], 1 })
      d.frame(x + 5, ry + 3, sz, sz, { 0, 0, 0, 0.6 }, 1)
      tx = x + 5 + sz + 7
    end
    d.text(fit(self, r.label, x + w - tx - 8), tx, ry + 3, r.dim and T.dim or T.text)
    self:addHit(x, ry, w, rowH, r.onClick, { hint = r.hint })
  end
  d.unclip()
  if maxScroll > 0 then   -- scrollbar
    local th = max(10, floor(h * visible / #rows))
    local ty = y + floor((h - th) * self[scrollKey] / maxScroll)
    d.rect(x + w - 4, y, 4, h, T.border)
    d.rect(x + w - 4, ty, 4, th, T.dim)
  end
  self:addHit(x, y, w, h, nil, { scroll = function(delta) self[scrollKey] = clamp(self[scrollKey] + delta * 2, 0, maxScroll) end })
end

function Editor:drawBlockPanel(x, y, w, h)
  local d, lh = self.d, self.host.lineHeight
  local bh = lh + 10
  local cy = section(self, x, y + 6, w, "TILE TYPES")
  self:button(x + 6, cy, w - 12, bh, "+ New Tile Type", function() self:newTileDialog() end,
    { primary = true, hint = "Make a new tile type: pick a colour and a name" })
  cy = cy + bh + 6

  local footer = (lh + 8) + (bh + 4) + (bh + 4) + 6
  local rows = {}
  for i, def in ipairs(self.map.palette) do
    rows[i] = { label = def.name .. (def.solid == false and " (soft)" or ""), color = def.color, active = i == self.cur,
      hint = "Click to paint with this tile type",
      onClick = function(b) if b == 1 then self.cur = i end end }
  end
  self:drawList(x + 4, cy, w - 8, max(lh + 6, y + h - footer - cy), rows, "palScroll")

  local fy = y + h - footer + 4
  local def = self:curDef()
  if def then
    d.text(fit(self, ("%s   %s"):format(def.name, toHex(def.color)), w - 16), x + 8, fy, T.dim)
  end
  fy = fy + lh + 8
  local half = floor((w - 8 - 4) / 2)
  self:button(x + 4, fy, half, bh, "Edit tile", function() self:editTileDialog() end, { hint = "Change this tile type's name and colour" })
  self:button(x + 8 + half, fy, half, bh, def and def.solid ~= false and "Solid: yes" or "Solid: no",
    function() self:toggleSolid() end, { active = def and def.solid ~= false, hint = "Solid tiles stop the play-test walker" })
  fy = fy + bh + 4
  local sw = bh
  self:button(x + 4, fy, w - 8 - sw - 4, bh, "Sky colour", function() self:skyDialog() end, { hint = "Background colour: " .. toHex(self.map.sky) })
  d.rect(x + w - 4 - sw, fy, sw, bh, { self.map.sky[1], self.map.sky[2], self.map.sky[3], 1 })
  d.frame(x + w - 4 - sw, fy, sw, bh, T.border, 1)
end

function Editor:inspectorRows()
  local e = self.sel
  local rows = {}
  if not e then return rows end
  local def = self.entityIndex[e.type]
  rows[#rows + 1] = { label = "type  " .. e.type, dim = true }
  rows[#rows + 1] = { label = "name  " .. (e.name ~= "" and e.name or "-"), onClick = function() self:editEntityField(e, "name", "string") end }
  for _, k in ipairs({ "x", "y", "z", "yaw" }) do
    rows[#rows + 1] = { label = k .. "  " .. fmt(e[k] or 0), onClick = function() self:editEntityField(e, k, "number") end }
  end
  for _, pd in ipairs(def and def.props or {}) do
    local v = e.props[pd.name]
    if v == nil then v = pd.default end
    rows[#rows + 1] = { label = pd.name .. "  " .. (pd.kind == "bool" and (v and "yes" or "no") or tostring(v)),
      onClick = function() self:editEntityProp(e, pd) end }
  end
  return rows
end

function Editor:drawEntityPanel(x, y, w, h)
  local d, lh = self.d, self.host.lineHeight
  local bh = lh + 10
  local cy = section(self, x, y + 6, w, "ENTITIES")
  self:button(x + 6, cy, w - 12, bh, "+ New Entity", function() self:newEntityDialog() end,
    { primary = true, hint = "Make a new kind of entity: pick a colour and a name" })
  cy = cy + bh + 6

  local rows = {}
  for _, def in ipairs(self.entityTypes) do
    rows[#rows + 1] = { label = def.name, color = def.color, active = def.name == self.entityType,
      hint = "Click, then click the grid to place one",
      onClick = function() self.entityType = def.name; self:setTool("entity") end }
  end
  local custom = self.entityIndex[self.entityType] and self.entityIndex[self.entityType].custom
  local typeBtns = custom and (bh + 4) or 0
  local listH = clamp(#rows * (lh + 6), 3 * (lh + 6), floor(h * 0.4))
  self:drawList(x + 4, cy, w - 8, listH, rows, "entScroll")
  local iy = cy + listH + 4
  if custom then
    local half = floor((w - 8 - 4) / 2)
    self:button(x + 4, iy, half, bh, "Edit type", function() self:editEntityTypeDialog() end, { hint = "Change this entity's name and colour" })
    self:button(x + 8 + half, iy, half, bh, "Delete type", function() self:deleteEntityType() end, { hint = "Remove this entity type (none may be placed)" })
    iy = iy + typeBtns
  end
  iy = iy + 6
  iy = section(self, x, iy, w, self.sel and "SELECTED" or "NOTHING SELECTED")
  local footerH = lh + 8 + 4
  if self.sel then
    local irows = self:inspectorRows()
    self:drawList(x + 4, iy, w - 8, max(lh + 6, y + h - iy - footerH - 4), irows, "inspScroll")
    local by = y + h - footerH
    local bw = floor((w - 8 - 8) / 3)
    self:button(x + 4, by, bw, lh + 8, "Delete", function() self:deleteSelected() end, { hint = "Delete selected (Del)" })
    self:button(x + 8 + bw, by, bw, lh + 8, "Dup", function() self:duplicateSelected() end, { hint = "Duplicate (Ctrl+D)" })
    self:button(x + 12 + 2 * bw, by, bw, lh + 8, "Rot", function() self:rotateSelected(90) end, { hint = "Rotate 90 (R)" })
  else
    d.text(fit(self, "Click the grid to place", w - 16), x + 8, iy, T.dim)
    d.text(fit(self, "a '" .. tostring(self.entityType) .. "'.", w - 16), x + 8, iy + lh + 2, T.dim)
    d.text(fit(self, "Click one to select it.", w - 16), x + 8, iy + 2 * (lh + 2), T.dim)
  end
end

function Editor:drawRightPanel()
  local d = self.d
  local x, y, w = self.x + self.w - self.RW, self.y + self.TBh, self.RW
  local h = self.h - self.TBh - self.SB
  d.rect(x, y, w, h, T.panel)
  d.rect(x, y, 1, h, T.border)
  d.clip(x, y, w, h)
  self:addHit(x, y, w, h, nil, { block = true })
  if ENTITY_TOOLS[self.tool] then self:drawEntityPanel(x, y, w, h) else self:drawBlockPanel(x, y, w, h) end
  d.unclip()
end

-- First-steps card on a fresh, untouched map. Goes away on the first edit or with "Got it" (for the session),
-- and never shows while Options > Hints is Off.
local TIP = {
  "Start here",
  "1  Pick a tile type on the right, or make your own",
  "2  Click and drag the grid to paint, right-click erases",
  "3  Press 5 for entities (players, enemies, your own)",
  "4  Ctrl+S saves, F5 walks around your map",
}

function Editor:tipVisible()
  if self.hintAllowed then
    if not self.hintAllowed() then return false end
  elseif self.tipOff then
    return false
  end
  return self.mode == "edit" and not self.path and #self.hist.undoStack == 0
    and not self.dlg and not self.modal and not self.help
end

function Editor:drawTip()
  if not self:tipVisible() then return end
  local d, lh = self.d, self.host.lineHeight
  local tw = 0
  for _, l in ipairs(TIP) do tw = max(tw, self.tw(l)) end
  local bw, bh = tw + 32, #TIP * (lh + 3) + lh + 26
  if bw > self.vw - 16 or bh > self.vh - 16 then return end
  local bx, by = self.vx + 12, self.vy + self.vh - bh - 12
  d.rect(bx - 1, by - 1, bw + 2, bh + 2, T.accent)
  d.rect(bx, by, bw, bh, { T.panel[1], T.panel[2], T.panel[3], 0.96 })
  for i, l in ipairs(TIP) do d.text(l, bx + 16, by + 10 + (i - 1) * (lh + 3), i == 1 and T.accent or T.text) end
  -- Register the card's blocking hit FIRST: hits are tested last-to-first, so
  -- anything added after the button would swallow its click.
  self:addHit(bx, by, bw, bh, nil, { block = true })
  local gw = self.tw("Got it") + 20
  self:button(bx + bw - gw - 10, by + bh - lh - 16, gw, lh + 8, "Got it", function()
    self.tipOff = true
    if self.hintDismiss then self.hintDismiss() end
  end, { hint = "Hide this" })
end

--------------------------------------------------------------- dialog ----

function Editor:drawDialog()
  local dl = self.dlg
  if not dl then return end
  local d, lh, cw = self.d, self.host.lineHeight, self.host.charWidth
  local pad = 16
  local sq = clamp(floor(min(self.w, self.h) * 0.3), 96, 176)
  local hueW, gap = 18, 12
  local rightW = max(110, 12 * cw)
  local bw = min(self.w - 20, pad * 2 + sq + gap + hueW + gap + rightW)
  local rows = (dl.name ~= nil) and 1 or 0
  local nameH = rows > 0 and (lh + 12) or 0
  local per = 8
  local sw = floor((bw - pad * 2 - (per - 1) * 4) / per)
  local presetH = 2 * sw + 4
  local bh = pad + lh + 10 + nameH + sq + 12 + lh + 4 + presetH + 14 + (lh + 12) + pad
  local bx, by = self.x + floor((self.w - bw) / 2), self.y + max(0, floor((self.h - bh) / 2))

  d.rect(self.x, self.y, self.w, self.h, { 0, 0, 0, 0.55 })
  self:addHit(self.x, self.y, self.w, self.h, nil, { modal = true })
  d.rect(bx - 1, by - 1, bw + 2, bh + 2, T.accent)
  d.rect(bx, by, bw, bh, T.panel)

  local cy = by + pad
  d.text(dl.title or "Colour", bx + pad, cy, T.accent)
  cy = cy + lh + 10
  if dl.name ~= nil then
    local label = (dl.nameLabel or "Name")
    local lw = self.tw(label) + 12
    d.text(label, bx + pad, cy + 6, T.dim)
    local shown = dl.name ~= "" and dl.name or "(click to type a name)"
    self:button(bx + pad + lw, cy, bw - pad * 2 - lw, lh + 10, shown, function() self:dlgEditName() end,
      { modal = true, hint = "Click to type a name" })
    cy = cy + lh + 12
  end

  -- saturation / value square
  local sx, sy = bx + pad, cy
  local N = 20
  local cs = sq / N
  for i = 0, N - 1 do
    for j = 0, N - 1 do
      local r, g, b = hsv2rgb(dl.h, (i + 0.5) / N, 1 - (j + 0.5) / N)
      local x1, y1 = sx + floor(i * cs), sy + floor(j * cs)
      d.rect(x1, y1, floor((i + 1) * cs) - floor(i * cs), floor((j + 1) * cs) - floor(j * cs), { r, g, b, 1 })
    end
  end
  d.frame(sx - 1, sy - 1, sq + 2, sq + 2, T.border, 1)
  local mx, my = sx + dl.s * (sq - 1), sy + (1 - dl.v) * (sq - 1)
  d.frame(mx - 5, my - 5, 10, 10, { 0, 0, 0, 1 }, 2)
  d.frame(mx - 4, my - 4, 8, 8, { 1, 1, 1, 1 }, 1)

  -- hue bar
  local hx = sx + sq + gap
  local HN = 36
  local hs = sq / HN
  for i = 0, HN - 1 do
    local r, g, b = hsv2rgb((i + 0.5) / HN, 1, 1)
    d.rect(hx, sy + floor(i * hs), hueW, floor((i + 1) * hs) - floor(i * hs), { r, g, b, 1 })
  end
  d.frame(hx - 1, sy - 1, hueW + 2, sq + 2, T.border, 1)
  local hy = sy + dl.h * (sq - 1)
  d.rect(hx - 3, floor(hy) - 1, hueW + 6, 3, { 0, 0, 0, 1 })
  d.rect(hx - 2, floor(hy), hueW + 4, 1, { 1, 1, 1, 1 })
  self.dlgGeo = { sx = sx, sy = sy, sq = sq, hx = hx, hy = sy, hw = hueW }

  -- preview (old | new) + hex
  local px = hx + hueW + gap
  local pw = bx + bw - pad - px
  local c, o = dl.color, dl.orig
  d.text("Preview", px, sy, T.dim)
  local py = sy + lh + 4
  local ph = 3 * lh
  d.rect(px, py, floor(pw / 2), ph, { o[1], o[2], o[3], 1 })
  d.rect(px + floor(pw / 2), py, pw - floor(pw / 2), ph, { c[1], c[2], c[3], 1 })
  d.frame(px, py, pw, ph, T.border, 1)
  d.text("was", px + 4, py + ph + 2, T.dim)
  d.text("new", px + floor(pw / 2) + 4, py + ph + 2, T.dim)
  local hyb = py + ph + lh + 10
  self:button(px, hyb, pw, lh + 10, toHex(c), function() self:dlgEditHex() end, { modal = true, hint = "Click to type a #rrggbb colour" })

  -- quick colours
  cy = sy + sq + 12
  d.text("Quick colours", bx + pad, cy, T.dim)
  cy = cy + lh + 4
  for i, p in ipairs(PRESETS) do
    local col, row = (i - 1) % per, floor((i - 1) / per)
    local x1, y1 = bx + pad + col * (sw + 4), cy + row * (sw + 4)
    d.rect(x1, y1, sw, sw, { p[1], p[2], p[3], 1 })
    d.frame(x1, y1, sw, sw, inRect(self.mx, self.my, x1, y1, sw, sw) and { 1, 1, 1, 1 } or { 0, 0, 0, 0.6 }, 1)
    self:addHit(x1, y1, sw, sw, function() self:dlgSetRGB(p[1], p[2], p[3]) end, { modal = true })
  end

  local by2 = by + bh - pad - (lh + 12)
  local b1 = max(110, self.tw(dl.okLabel or "OK") + 30)
  self:button(bx + bw - pad - b1, by2, b1, lh + 12, dl.okLabel or "OK", function() self:dlgAccept() end,
    { modal = true, primary = true, hint = "Enter" })
  self:button(bx + bw - pad - b1 - 8 - 90, by2, 90, lh + 12, "Cancel", function() self:dlgCancel() end, { modal = true, hint = "Esc" })
end

function Editor:statusText()
  local cx, cy = self:cellAt(self.mx, self.my)
  local at = self:inViewport(self.mx, self.my) and ("  (%d, %d)"):format(cx, cy) or ""
  local def = self:curDef()
  return ("%s%s  layer %d  %s  zoom %d%s"):format(self:name(), self:isModified() and "*" or "", self.layer,
    ENTITY_TOOLS[self.tool] and (self.entityType or "") or (def and def.name or ""), floor(self.cam.zoom), at)
end

function Editor:drawStatusBar()
  local d, lh = self.d, self.host.lineHeight
  local y = self.y + self.h - self.SB
  d.rect(self.x, y, self.w, self.SB, T.header)
  local text = self.hint
  if not text then
    if self.mode == "play" then text = "Play-test: WASD / arrows move, Shift runs, Esc or F5 returns"
    else text = TOOL_BY_ID[self.tool].hint end
  end
  d.clip(self.x, y, self.w, self.SB)
  d.text(text, self.x + 8, y + floor((self.SB - lh) / 2), T.dim)
  d.unclip()
end

local HELP = {
  "TOOLS       1 Pencil  2 Box  3 Paint  4 Pick  5 Entity  6 Select  7 Fill",
  "PLACE       LMB place / RMB erase.  Entity tool: LMB place, RMB delete, Shift = free",
  "VIEW        wheel zoom   MMB drag or Space+LMB pan   WASD / arrows pan (Shift faster)",
  "            F focus selection or map   Home fit map   G grid   L hide layers below",
  "LAYERS      Q / E (or [ ]) layer down / up     Shift+wheel too",
  "TILES       , . or Ctrl+wheel previous / next tile type     I pick under cursor",
  "            \"+ New Tile Type\" (right panel) makes one: pick a colour, type a name",
  "ENTITIES    \"+ New Entity\" makes your own: a colour and a name, then click the grid",
  "            Del / X delete   R rotate (Shift+R back)   Ctrl+D duplicate   Esc deselect",
  "FILES       Ctrl+S save   Ctrl+Shift+S save as   Ctrl+O open   Ctrl+N new   Ctrl+G export",
  "EDIT        Ctrl+Z undo   Ctrl+Y or Ctrl+Shift+Z redo",
  "PLAY        F5 walk the map from player_start in 2D (Esc returns)",
  "",
  "Maps are the g3d map editor's format (maps/*.lua), so the 3D editor opens them too.",
  "Press any key or click to close.",
}

function Editor:drawHelp()
  local d, lh, cw = self.d, self.host.lineHeight, self.host.charWidth
  local bw = min(self.w - 40, 84 * cw + 24)
  local bh = (#HELP + 2) * (lh + 2) + 16
  local bx, by = self.x + floor((self.w - bw) / 2), self.y + floor((self.h - bh) / 2)
  d.rect(bx - 1, by - 1, bw + 2, bh + 2, T.accent)
  d.rect(bx, by, bw, bh, T.panel)
  d.clip(bx, by, bw, bh)
  d.text("MAP EDITOR (2D)", bx + 12, by + 8, T.accent)
  for i, line in ipairs(HELP) do d.text(line, bx + 12, by + 8 + (i + 1) * (lh + 2), T.text) end
  d.unclip()
  self:addHit(self.x, self.y, self.w, self.h, function() self.help = false end, { modal = true })
end

function Editor:drawModal()
  local d, lh = self.d, self.host.lineHeight
  local m = self.modal
  local bw = max(self.tw(m.text) + 40, 300)
  local bh = lh * 2 + 52
  local bx, by = self.x + floor((self.w - bw) / 2), self.y + floor((self.h - bh) / 2)
  d.rect(self.x, self.y, self.w, self.h, { 0, 0, 0, 0.45 })
  d.rect(bx - 1, by - 1, bw + 2, bh + 2, T.warn)
  d.rect(bx, by, bw, bh, T.panel)
  d.text(m.text, bx + 20, by + 12, T.text)
  local btnW = 110
  self:button(bx + bw / 2 - btnW - 6, by + bh - lh - 18, btnW, lh + 8, m.yes .. " (Y)",
    function() self.modal = nil; m.onYes() end, { modal = true })
  self:button(bx + bw / 2 + 6, by + bh - lh - 18, btnW, lh + 8, "Cancel (N)", function() self.modal = nil end, { modal = true })
  self:addHit(self.x, self.y, self.w, self.h, nil, { modal = true })
end

function Editor:draw(x, y, w, h)
  if x then self:layout(x, y, w, h) end
  self.hits, self.hint = {}, nil
  self.mx, self.my = self.getMouse()
  local d = self.d
  d.rect(self.x, self.y, self.w, self.h, T.backdrop)
  if self.mode == "edit" then
    self:drawToolbar()
    self:drawToolColumn()
    self:drawRightPanel()
  end
  self:drawWorld()
  self:drawStatusBar()
  self:drawTip()
  if self.help then self:drawHelp() end
  if self.modal then self:drawModal() end
  if self.dlg then self:drawDialog() end
end

return Editor
