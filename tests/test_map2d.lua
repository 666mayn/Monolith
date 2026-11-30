-- tests/test_map2d.lua : the 2D map editor (map2d/) driven headless with a recording draw table.
-- Run from the project root:   texlua tests/test_map2d.lua     (or luajit / lua)
package.path = "./?.lua;./?/init.lua;" .. package.path

local passed, failed = 0, 0
local function eq(name, got, want)
  if got == want then passed = passed + 1
  else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(name, tostring(got), tostring(want))) end
end
local function ok(name, cond) eq(name, not not cond, true) end

local Editor = require("map2d.editor")
local Map = require("map2d.map")

------------------------------------------------------------------ harness --
local calls = {}
local d = setmetatable({}, { __index = function(_, name) return function(...) calls[#calls + 1] = { name, ... } end end })
local keys = {}
local asked, toasts = {}, {}
local mouseX, mouseY = 0, 0
local TMP = "/tmp/map2d_test_maps"
os.execute("rm -rf " .. TMP .. " && mkdir -p " .. TMP)

-- the real default palette is ONE grey tile; most tests want several types to switch between
local function manyTiles()
  local p = {}
  for i = 1, 8 do p[i] = { name = "tile" .. i, color = { i / 10, 0.5, 0.5 }, solid = true } end
  return p
end

local function newEditor(extra)
  local o = {
    palette = manyTiles,
    d = d, host = { lineHeight = 16, charWidth = 8 },
    isDown = function(...) for _, k in ipairs({ ... }) do if keys[k] then return true end end return false end,
    getMouse = function() return mouseX, mouseY end,
    ask = function(opts) asked[#asked + 1] = opts; return opts end,
    toast = function(t, secs, kind) toasts[#toasts + 1] = { t, kind } end,
    listMaps = function() return { "alpha", "beta" } end,
    mapDir = TMP, gameDir = TMP .. "/levels",
  }
  for k, v in pairs(extra or {}) do o[k] = v end
  local ed = Editor.new(o)
  ed:layout(0, 28, 1280, 664)
  return ed
end

local function frame(ed) calls = {}; ed:draw() end
local function at(ed, cx, cy)      -- screen position of the centre of cell (cx,cy)
  local sx, sy = ed:toScreen(cx + 0.5, cy + 0.5)
  return math.floor(sx), math.floor(sy)
end
local function click(ed, cx, cy, button)
  local x, y = at(ed, cx, cy)
  mouseX, mouseY = x, y
  ed:mousemoved(x, y, 0, 0); ed:mousepressed(x, y, button or 1); ed:mousereleased(x, y, button or 1)
end
local function drag(ed, from, to, button)
  button = button or 1
  local x1, y1 = at(ed, from[1], from[2]); local x2, y2 = at(ed, to[1], to[2])
  ed:mousemoved(x1, y1, 0, 0); ed:mousepressed(x1, y1, button)
  ed:mousemoved(x2, y2, 0, 0); ed:mousereleased(x2, y2, button)
end
local function press(ed, key, mods) ed:keypressed(key, key, false, mods or {}) end

------------------------------------------------------------------ basics --
local ed = newEditor()
frame(ed)
ok("draw issues calls", #calls > 100)
eq("starter map has a 16x16 floor", ed.map.count, 256)
eq("starts clean", ed:isModified(), false)
eq("new maps start on layer 1 (above the floor)", ed.layer, 1)
eq("default tool", ed.tool, "pencil")

-- coordinate round trip
local sx, sy = ed:toScreen(3.5, 4.5)
local cx, cy = ed:cellAt(sx, sy)
eq("toScreen/cellAt x", cx, 3); eq("toScreen/cellAt y", cy, 4)

-- pencil: place above the floor on layer 1, erase, undo, redo
press(ed, "e"); eq("E raises layer", ed.layer, 2)
press(ed, "q"); eq("Q lowers layer", ed.layer, 1)
click(ed, 5, 5, 1)
eq("pencil places", ed.map:get(5, 5, 1), 1)
eq("dirty after edit", ed:isModified(), true)
click(ed, 5, 5, 2)
eq("RMB erases", ed.map:get(5, 5, 1), 0)
press(ed, "z", { ctrl = true }); eq("undo erase", ed.map:get(5, 5, 1), 1)
press(ed, "z", { ctrl = true }); eq("undo place", ed.map:get(5, 5, 1), 0)
press(ed, "y", { ctrl = true }); eq("redo place", ed.map:get(5, 5, 1), 1)
press(ed, "z", { ctrl = true, shift = true }); eq("ctrl+shift+Z redoes (re-applies the erase)", ed.map:get(5, 5, 1), 0)

-- pencil drag leaves no gaps and is ONE undo step
ed = newEditor()
drag(ed, { 0, 8 }, { 7, 11 })
local n = 0
for x = 0, 7 do for y = 8, 11 do if ed.map:get(x, y, 1) ~= 0 then n = n + 1 end end end
ok("pencil drag draws a connected line (>= 8 cells)", n >= 8)
eq("drag is a single undo step", #ed.hist.undoStack, 1)
press(ed, "z", { ctrl = true })
eq("undo removes the whole stroke", ed.map:get(0, 8, 1) + ed.map:get(7, 11, 1), 0)

-- box fill / carve
ed = newEditor(); press(ed, "2")
eq("key 2 = box", ed.tool, "box")
drag(ed, { 2, 2 }, { 5, 4 })
eq("box fills 4x3", ed.map.count, 256 + 12)
drag(ed, { 3, 3 }, { 4, 3 }, 2)
eq("RMB box carves", ed.map.count, 256 + 12 - 2)

-- paint changes type only where blocks exist
ed = newEditor(); press(ed, "3"); ed.layer = 0
ed.cur = 3
click(ed, 1, 1); click(ed, 40, 40)
eq("paint recolours existing", ed.map:get(1, 1, 0), 3)
eq("paint ignores air", ed.map:get(40, 40, 0), 0)

-- pick
ed = newEditor(); ed.cur = 1; press(ed, "4"); ed.map:set(2, 2, 0, 4); click(ed, 2, 2)
eq("pick takes the type", ed.cur, 4)
press(ed, "i"); -- keyboard pick with mouse over last cell
eq("I picks too", ed.cur, 4)

-- fill: a walled room
ed = newEditor()
for i = 0, 6 do ed.map:set(i, 0, 1, 2); ed.map:set(i, 6, 1, 2); ed.map:set(0, i, 1, 2); ed.map:set(6, i, 1, 2) end
ed.hist:clear(); ed.savedVersion = ed.hist.version
ed.cur = 5; press(ed, "7")
click(ed, 3, 3)
local filled = 0
for x = 1, 5 do for y = 1, 5 do if ed.map:get(x, y, 1) == 5 then filled = filled + 1 end end end
eq("flood fill fills the room (5x5)", filled, 25)
eq("flood fill stays inside walls", ed.map:get(8, 3, 1), 0)
press(ed, "z", { ctrl = true })
eq("flood fill undoes in one step", ed.map:get(3, 3, 1), 0)
-- open area: bounded by map bounds + margin, so it finishes instead of running away
click(ed, 30, 30)
ok("fill in open space does not hang or explode", ed.map:get(30, 30, 1) == 5 or #toasts > 0)

-- entities
ed = newEditor(); press(ed, "5")
eq("key 5 = entity", ed.tool, "entity")
click(ed, 3, 3)
local e = ed.map:firstEntity("player_start")
ok("entity placed", e ~= nil)
eq("entity snaps to cell centre", e.x, 3.5)
eq("entity z = layer", e.z, 1)
eq("selected after placing", ed.sel, e)
click(ed, 9, 9)                                    -- unique type: placing again MOVES it
eq("unique entity moves, not duplicates", #ed.map:findEntities("player_start"), 1)
eq("... to the new cell", e.x, 9.5)
ed.entityType = "pickup"; click(ed, 2, 12)
local pk = ed.map:firstEntity("pickup")
ok("pickup placed with default props", pk and pk.props.item == "coin" and pk.props.amount == 1)
-- move via select tool drag
press(ed, "6"); drag(ed, { 2, 12 }, { 6, 12 })
eq("select-drag moves entity", pk.x, 6.5)
press(ed, "z", { ctrl = true }); eq("move undone in one step", pk.x, 2.5)
-- inspector prompts
asked = {}
ed.sel = pk
for _, r in ipairs(ed:inspectorRows()) do if r.label:find("^amount") then r.onClick() end end
eq("clicking a prop asks for a value", #asked, 1)
asked[1].onSubmit("7")
eq("prop updated from prompt", pk.props.amount, 7)
asked[1].onSubmit("abc")
eq("bad number leaves the prop alone", pk.props.amount, 7)
press(ed, "r"); eq("R rotates 90", pk.yaw, 90)
press(ed, "r", { shift = true }); eq("Shift+R rotates back", pk.yaw, 0)
press(ed, "d", { ctrl = true }); eq("Ctrl+D duplicates", #ed.map:findEntities("pickup"), 2)
press(ed, "delete"); eq("Del removes the selected copy", #ed.map:findEntities("pickup"), 1)
press(ed, "5"); click(ed, 2, 12, 2)
eq("RMB with entity tool deletes", #ed.map:findEntities("pickup"), 0)
-- waypoints draw as routes
ed.entityType = "waypoint"
click(ed, 1, 1); click(ed, 6, 1); click(ed, 6, 6)
for _, w in ipairs(ed.map:findEntities("waypoint")) do w.props.route = "patrol" end
frame(ed)
local lines = 0
for _, c in ipairs(calls) do if c[1] == "line" then lines = lines + 1 end end
ok("routes draw as lines", lines >= 3)

----------------------------------------------------------- view / camera --
ed = newEditor()
local before = ed.cam.zoom
local mx, my = at(ed, 8, 8)
mouseX, mouseY = mx, my; ed:mousemoved(mx, my, 0, 0)
local wx0 = ed:toWorld(mx, my)
ed:wheelmoved(0, 3)
ok("wheel zooms in", ed.cam.zoom > before)
eq("zoom is anchored on the cursor", math.floor(ed:toWorld(mx, my) * 1000), math.floor(wx0 * 1000))
for _ = 1, 40 do ed:wheelmoved(0, -3) end
eq("zoom clamps at the minimum", ed.cam.zoom, 3)
for _ = 1, 80 do ed:wheelmoved(0, 3) end
eq("zoom clamps at the maximum", ed.cam.zoom, 96)
-- pan with MMB
ed:focusMap(); local px = ed.cam.x
ed:mousepressed(mx, my, 3); ed:mousemoved(mx - 48, my, -48, 0); ed:mousereleased(mx - 48, my, 3)
ok("MMB drag pans the camera", ed.cam.x > px)
-- WASD pans in update, but not with ctrl held and not while a prompt is open
ed:focusMap(); px = ed.cam.x
keys.d = true; ed:update(0.1); keys.d = nil
ok("D pans right", ed.cam.x > px)
px = ed.cam.x; keys.d, keys.lctrl = true, true; ed:update(0.1); keys.d, keys.lctrl = nil, nil
eq("Ctrl+D does not pan", ed.cam.x, px)
local blocked = newEditor({ blocked = function() return true end })
px = blocked.cam.x; keys.d = true; blocked:update(0.1); keys.d = nil
eq("no panning while a prompt is open", blocked.cam.x, px)
-- layers & isolation
ed.layer = 3; press(ed, "q"); eq("Q lowers layer (again)", ed.layer, 2)
frame(ed); local rectsAll = #calls
press(ed, "l"); frame(ed)
ok("L (isolate) draws fewer cells on an empty upper layer", #calls <= rectsAll)

--------------------------------------------------------------- palette --
-- the out-of-the-box palette is a single grey "Default" tile
do
  local fresh = newEditor({ palette = false })
  eq("fresh palette has one tile type", #fresh.map.palette, 1)
  eq("... named Default", fresh.map.palette[1].name, "Default")
  local c = fresh.map.palette[1].color
  ok("... and it is grey", c[1] == c[2] or math.abs(c[1] - c[2]) < 0.1)
  eq("starter floor uses it", fresh.map:get(3, 3, 0), 1)
  eq("fresh map has no custom entity types", #fresh.map.entityTypes, 0)
end

ed = newEditor()
local pal0 = #ed.map.palette
ed.cur = 2; press(ed, ".")
eq(". next block", ed.cur, 3)
press(ed, ","); press(ed, ","); press(ed, ",")
eq(", wraps around", ed.cur, pal0)

-- "+ New Tile Type": a dialog with a name and a colour
ed = newEditor(); frame(ed)
local newTile
for _, h in ipairs(ed.hits) do if h.hint and h.hint:find("^Make a new tile type") then newTile = h end end
ok("right panel has a + New Tile Type button", newTile ~= nil)
asked = {}
ed:mousepressed(newTile.x + 2, newTile.y + 2, 1); ed:mousereleased(newTile.x + 2, newTile.y + 2, 1)
ok("clicking it opens the dialog", ed.dlg ~= nil)
ok("dialog starts with the name prompt", asked[1] and asked[1].label:find("^Tile name") ~= nil)
eq("a new item's prompt starts empty (typing replaces the default)", asked[1].text, "")
asked[1].onSubmit("")
eq("empty Enter keeps the default name", ed.dlg.name, "Tile 9")
asked[1].onSubmit("  Lava  ")
eq("name is trimmed", ed.dlg.name, "Lava")
frame(ed); ok("dialog draws", #calls > 400)
-- colour: hex field
asked = {}; ed:dlgEditHex(); asked[1].onSubmit("#ff0000")
eq("hex sets the colour", Editor.toHex(ed.dlg.color), "#ff0000")
asked[1].onSubmit("nonsense")
eq("bad hex is ignored", Editor.toHex(ed.dlg.color), "#ff0000")
-- colour: square + hue bar
frame(ed)
local g = ed.dlgGeo
ed:mousepressed(g.hx + 2, g.hy + (g.sq - 1) / 3, 1)              -- hue bar, a third of the way down = green-ish
ok("hue bar picks a hue", ed.dlg.h > 0.3 and ed.dlg.h < 0.36)
ed:mousemoved(g.sx + g.sq - 1, g.sy, 0, 0)                        -- drag into the top-right corner
ed:mousepressed(g.sx + g.sq - 1, g.sy, 1)
eq("square top-right = full saturation", math.floor(ed.dlg.s * 100), 100)
eq("... and full value", math.floor(ed.dlg.v * 100), 100)
ed:mousereleased(g.sx, g.sy, 1)
eq("dragging stops on release", ed.dlg.drag, nil)
local r, gg, b = Editor.hsv2rgb(0, 1, 1); eq("hsv red", r + gg + b, 1)
local h2 = Editor.rgb2hsv(0.5, 0.5, 0.5, 0.7); eq("greys keep the old hue", h2, 0.7)
-- preset swatch
local preset
for _, h in ipairs(ed.hits) do if h.modal and h.w == h.h and h.click and h.w < 60 then preset = h end end
ok("quick-colour swatches exist", preset ~= nil)
ed:dlgSetRGB(1, 1, 1); ed:mousepressed(preset.x + 1, preset.y + 1, 1)
ok("clicking a swatch sets the colour", Editor.toHex(ed.dlg.color) ~= "#ffffff")
-- clicks behind the dialog do nothing
local before = ed.map.count
ed:mousepressed(at(ed, 5, 5)); ed:mousereleased(at(ed, 5, 5))
eq("clicks behind the dialog do not paint", ed.map.count, before)
-- create
ed:dlgSetRGB(1, 0, 0)
press(ed, "return")
eq("Enter creates the tile type", #ed.map.palette, 9)
eq("... selected", ed.cur, 9)
eq("... with the name", ed.map.palette[9].name, "Lava")
eq("... and the colour", Editor.toHex(ed.map.palette[9].color), "#ff0000")
eq("... solid by default", ed.map.palette[9].solid, true)
eq("dialog closed", ed.dlg, nil)
eq("palette change marks the map modified", ed:isModified(), true)
-- empty name is refused, Esc cancels
ed:newTileDialog(); ed.dlg.name = ""
press(ed, "return"); ok("empty name keeps the dialog open", ed.dlg ~= nil)
press(ed, "escape"); eq("Esc cancels", ed.dlg, nil); eq("... and creates nothing", #ed.map.palette, 9)
-- edit the current tile
ed:editTileDialog(); ed.dlg.name = "Lava2"; ed:dlgSetRGB(0, 1, 0); ed:dlgAccept()
eq("edit applies the name", ed:curDef().name, "Lava2")
eq("edit applies the colour", Editor.toHex(ed:curDef().color), "#00ff00")
-- sky + solid
ed:skyDialog(); ed:dlgSetRGB(16 / 255, 32 / 255, 48 / 255); ed:dlgAccept()
eq("sky colour set", Editor.toHex(ed.map.sky), "#102030")
ed:toggleSolid(); eq("solid toggle", ed:curDef().solid, false)
do local r, g, b = Editor.parseHex("#fff"); eq("short hex", math.floor(r + g + b), 3) end
-- keys do not leak through the dialog
ed:newTileDialog(); local t0, l0 = ed.tool, ed.layer
press(ed, "2"); press(ed, "e")
eq("tool keys are ignored while the dialog is open", ed.tool, t0); eq("... layer keys too", ed.layer, l0)
ed:dlgCancel()

-- "+ New Entity": name + colour, saved with the map
ed = newEditor(); press(ed, "5"); frame(ed)
local newEnt
for _, h in ipairs(ed.hits) do if h.hint and h.hint:find("^Make a new kind of entity") then newEnt = h end end
ok("entity panel has a + New Entity button", newEnt ~= nil)
asked = {}
ed:mousepressed(newEnt.x + 2, newEnt.y + 2, 1)
ok("entity dialog asks for a name", asked[1] and asked[1].label:find("^Entity name") ~= nil)
asked[1].onSubmit("Chest"); ed:dlgSetRGB(0.9, 0.7, 0.1); ed:dlgAccept()
eq("custom entity type exists", ed.entityIndex["Chest"] ~= nil, true)
eq("... is first in the list", ed.entityTypes[1].name, "Chest")
eq("... and selected", ed.entityType, "Chest")
eq("... with its colour", Editor.toHex(ed.entityIndex["Chest"].color), "#e6b31a")
eq("duplicate name refused", ed:addEntityType("Chest"), nil)
eq("empty name refused", ed:addEntityType("  "), nil)
eq("built-in names refused too", ed:addEntityType("light"), nil)
click(ed, 4, 4)
local chest = ed.map:firstEntity("Chest")
ok("custom entity can be placed", chest ~= nil and chest.x == 4.5)
frame(ed); ok("it draws", #calls > 100)
local saved = ed.map:serialize()
ok("custom types are written to the map file", saved:find("entity_types", 1, true) and saved:find('"Chest"', 1, true))
local back = Map.deserialize(saved, "x")
eq("... and read back", back.entityTypes[1] and back.entityTypes[1].name, "Chest")
local ed2 = newEditor(); ed2:setMap(back, nil)
eq("a reopened map shows the custom type", ed2.entityIndex["Chest"] ~= nil, true)
ok("a map without custom types has no entity_types key", not Map.new():serialize():find("entity_types", 1, true))
-- edit / delete
ed:editEntityTypeDialog(); ed.dlg.name = "Crate"; ed:dlgAccept()
eq("renamed", ed.entityIndex["Crate"] ~= nil and ed.entityIndex["Chest"] == nil, true)
eq("placed entities follow the rename", chest.type, "Crate")
ed:deleteEntityType()
eq("cannot delete a type that is placed", ed.entityIndex["Crate"] ~= nil, true)
ed.sel = chest; ed:deleteSelected(); ed:deleteEntityType()
eq("unused custom type deletes", ed.entityIndex["Crate"], nil)
eq("selection falls back to a built-in", ed.entityType ~= nil, true)
ed.entityType = "light"; ed:deleteEntityType()
eq("built-in types cannot be deleted", ed.entityIndex["light"] ~= nil, true)

-- first-steps card
ed = newEditor({ palette = false }); frame(ed)
ok("tip shows on a fresh map", ed:tipVisible())
click(ed, 4, 4)
eq("tip goes away after the first edit", ed:tipVisible(), false)
ed = newEditor(); ed.tipOff = true; eq("Got it hides it", ed:tipVisible(), false)
-- clicking the real "Got it" button (regression: the card's block hit used to swallow it)
ed = newEditor({ palette = false }); frame(ed)
local gotIt
for _, h in ipairs(ed.hits) do if h.hint == "Hide this" then gotIt = h end end
ok("Got it button exists", gotIt ~= nil)
do local x, y = gotIt.x + 2, gotIt.y + 2
  mouseX, mouseY = x, y
  ed:mousemoved(x, y, 0, 0); ed:mousepressed(x, y, 1); ed:mousereleased(x, y, 1) end
eq("clicking Got it hides the tip", ed:tipVisible(), false)

-- Options > Hints: the suite hands in hintAllowed() / hintDismiss()
do
  local allowed, dismissed = true, 0
  ed = newEditor({ palette = false,
    hintAllowed = function() return allowed end,
    hintDismiss = function() dismissed = dismissed + 1; allowed = false end })
  frame(ed)
  ok("hints On: the tip shows on a fresh map", ed:tipVisible())
  allowed = false
  eq("hints Off: the tip never shows", ed:tipVisible(), false)
  allowed = true; frame(ed)
  local g
  for _, h in ipairs(ed.hits) do if h.hint == "Hide this" then g = h end end
  ok("hints On: the Got it button is there", g ~= nil)
  local x, y = g.x + 2, g.y + 2
  mouseX, mouseY = x, y
  ed:mousemoved(x, y, 0, 0); ed:mousepressed(x, y, 1); ed:mousereleased(x, y, 1)
  eq("Got it tells the suite (session-wide)", dismissed, 1)
  eq("... and hides the tip", ed:tipVisible(), false)
  allowed = true                                      -- Options > Hints > On again
  ok("Hints > On brings the tip back on an untouched map", ed:tipVisible())
end

------------------------------------------------------------------ files --
ed = newEditor(); click(ed, 4, 4)
asked = {}
press(ed, "s", { ctrl = true })
eq("Ctrl+S on an unsaved map asks for a name", asked[1] and asked[1].label, "Save map as")
asked[1].onSubmit("my room")
ok("saved under maps dir with a safe name", io.open(TMP .. "/my_room.lua", "rb") ~= nil)
eq("clean after save", ed:isModified(), false)
local re = newEditor({ map = TMP .. "/my_room.lua" })
eq("reopened block", re.map:get(4, 4, 1), 1)
eq("reopened count", re.map.count, ed.map.count)
eq("reopened path", re.path, TMP .. "/my_room.lua")

-- export
toasts = {}
press(ed, "g", { ctrl = true })
ok("export writes into gameDir", io.open(TMP .. "/levels/my_room.lua", "rb") ~= nil)
-- export refuses unsaved work
click(ed, 5, 5)
toasts = {}; press(ed, "g", { ctrl = true })
eq("export refuses unsaved changes", toasts[1] and toasts[1][2], "error")

-- unsaved-changes guard on New / Open
press(ed, "n", { ctrl = true })
ok("New with unsaved work asks first", ed.modal ~= nil)
frame(ed)
ok("modal draws", #calls > 10)
press(ed, "escape"); eq("Esc cancels the modal", ed.modal, nil)
eq("... map unchanged", ed.map:get(5, 5, 1), 1)
press(ed, "n", { ctrl = true }); press(ed, "return")
eq("Enter confirms: fresh map", ed.map.count, 256)
eq("... path cleared", ed.path, nil)
asked = {}; press(ed, "o", { ctrl = true })
eq("Ctrl+O opens the picker with the map list", asked[1] and asked[1].items[1], "alpha")

-- open a real map file from the repo (the bundled demo)
local f = io.open("maps/demo.lua", "rb")
if f then
  f:close()
  local demo = newEditor({ map = "maps/demo.lua" })
  ok("bundled demo opens", demo.map.count > 100)
  frame(demo)
  ok("demo draws", #calls > 100)
  demo:focusMap()
  ok("focus fits the map on screen", demo.cam.zoom >= 3)
end
local room = newEditor({ map = "maps/test_room.lua" })
ok("bundled test_room opens", room.map.count > 100)
eq("test_room opens on the player_start layer", room.layer, 1)

-- opening a bad file reports instead of crashing
toasts = {}
local bad = io.open(TMP .. "/bad.lua", "wb"); bad:write("return {format='nope'}"); bad:close()
local res, err = ed:openPath(TMP .. "/bad.lua")
eq("bad map refused", res, false)
ok("bad map gives a message", err ~= nil)

------------------------------------------------------------- play-test --
ed = newEditor()
-- a wall of blocks at z=1 just right of the start
ed.map:set(5, 3, 1, 2); ed.map:set(5, 4, 1, 2)
ed.sel = nil
ed.map:addEntity{ type = "player_start", x = 3.5, y = 3.5, z = 1, yaw = 0, props = {} }
press(ed, "f5")
eq("F5 starts play mode", ed.mode, "play")
eq("player at player_start", ed.player.x, 3.5)
keys.d = true
for _ = 1, 60 do ed:update(1 / 30) end
keys.d = nil
ok("walker is stopped by a solid wall", ed.player.x < 5 - 0.29)
ok("... but did move toward it", ed.player.x > 4)
keys.w = true; for _ = 1, 30 do ed:update(1 / 30) end; keys.w = nil
ok("walks freely along the wall", ed.player.y > 4)
frame(ed); ok("play mode draws", #calls > 50)
local camX = ed.cam.x
eq("camera follows the player", camX, ed.player.x)
press(ed, "escape"); eq("Esc leaves play mode", ed.mode, "edit")
eq("layer restored", ed.layer, 1)
-- soft (non-solid) blocks do not block
ed.map.palette[2].solid = false
press(ed, "f5"); keys.d = true
for _ = 1, 90 do ed:update(1 / 30) end
keys.d = nil
ok("non-solid blocks can be walked through", ed.player.x > 5.5)
press(ed, "f5")
eq("F5 toggles back", ed.mode, "edit")

-------------------------------------------------------------- misc / UI --
ed = newEditor()
press(ed, "f1"); eq("F1 opens help", ed.help, true); frame(ed); ok("help draws", #calls > 10)
press(ed, "a"); eq("any key closes help", ed.help, false)
-- every tool draws without error with the mouse over the canvas
for _, t in ipairs(Editor.TOOLS) do
  press(ed, t.key); eq("tool key " .. t.key, ed.tool, t.id)
  mouseX, mouseY = at(ed, 3, 3); frame(ed)
end
-- toolbar buttons are hit-testable: click Save via its hint
frame(ed)
local savedHit
for _, h in ipairs(ed.hits) do if h.hint and h.hint:find("^Save %(") then savedHit = h end end
ok("toolbar registers hit areas", savedHit ~= nil)
asked = {}
ed:mousepressed(savedHit.x + 2, savedHit.y + 2, 1)
eq("clicking Save runs it (asks for a name)", asked[1] and asked[1].label, "Save map as")
-- clicks on panels never reach the canvas
local count = ed.map.count
frame(ed)
ed:mousepressed(ed.x + ed.w - 20, ed.y + 200, 1); ed:mousereleased(ed.x + ed.w - 20, ed.y + 200, 1)
eq("panel clicks do not paint", ed.map.count, count)
-- tiny window does not crash
ed:layout(0, 28, 300, 200); frame(ed); ok("tiny layout draws", #calls > 0)
ed:layout(0, 28, 1280, 664)
-- status text
ok("status text mentions layer", ed:statusText():find("layer") ~= nil)

print(("\n%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
