-- tests/test_tiled.lua : pure-Lua Tiled (.tmj / .json / .lua) loader, GID flags, and isometric math.
package.path = "./?.lua;./?/init.lua;" .. package.path

local passed, failed = 0, 0
local function eq(name, got, want)
  if got == want then passed = passed + 1
  else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(name, tostring(got), tostring(want))) end
end
local function ok(name, c) eq(name, not not c, true) end

local Tiled = require("tiled")
local Json  = require("ai.json")

-- 1. GID flip bitflags
do
  local g0, h0, v0, d0 = Tiled.decodeGid(17)
  eq("plain gid", g0, 17); eq("plain fh", h0, false); eq("plain fv", v0, false); eq("plain fd", d0, false)

  local raw = 17 + 0x80000000 + 0x40000000 + 0x20000000
  local g1, h1, v1, d1 = Tiled.decodeGid(raw)
  eq("flagged gid", g1, 17); eq("flagged fh", h1, true); eq("flagged fv", v1, true); eq("flagged fd", d1, true)
end

-- 2. Path normalization
eq("normPath resolves ..", Tiled.normPath("maps/sub", "../tiles/world.png"), "maps/tiles/world.png")
eq("normPath resolves double ..", Tiled.normPath("maps/sub", "../../assets/t.png"), "assets/t.png")

-- 3. Isometric .tmj JSON map
do
  local tmj = Json.encode({
    orientation = "isometric",
    width = 4, height = 4, tilewidth = 64, tileheight = 32,
    tilesets = {
      { firstgid = 1, name = "iso", tilewidth = 64, tileheight = 32,
        image = "../assets/iso.png", imagewidth = 128, imageheight = 64, columns = 2, tilecount = 4 },
    },
    layers = {
      { type = "tilelayer", name = "Ground", width = 4, height = 4, visible = true,
        data = { 1, 2, 0, 0, 3, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 } },
      { type = "objectgroup", name = "Spawns", visible = true,
        objects = { { name = "Player", type = "spawn", x = 32, y = 32, width = 0, height = 0 } } },
    },
  })

  local m, err = Tiled.load("maps/level.tmj", {
    read = function(p) if p == "maps/level.tmj" then return tmj end return nil end,
    loadImage = function(p) return { path = p, getWidth = function() return 128 end, getHeight = function() return 64 end } end,
  })
  eq("tmj load no err", err, nil)
  ok("tmj loaded", m ~= nil)
  eq("orientation isometric", m.orientation, "isometric")
  eq("tileset image resolved", m.tilesets[1].imagePath, "assets/iso.png")
  ok("tile gid 4 indexed", m.tiles[4] ~= nil)
  eq("layers count", #m.layers, 2)
  eq("objects count", #m.objects, 1)

  local sx0, sy0 = m:tileToScreen(0, 0)
  eq("iso (0,0) x", sx0, 0); eq("iso (0,0) y", sy0, 0)
  local sx1, sy1 = m:tileToScreen(1, 0)
  eq("iso (1,0) x", sx1, 32); eq("iso (1,0) y", sy1, 16)
  local sx2, sy2 = m:tileToScreen(0, 1)
  eq("iso (0,1) x", sx2, -32); eq("iso (0,1) y", sy2, 16)
end

-- 4. Tiled .lua export + infinite chunks + nested group
do
  local luaMap = [[
    return {
      orientation = "orthogonal",
      width = 32, height = 32, tilewidth = 16, tileheight = 16,
      infinite = true,
      tilesets = {
        { firstgid = 1, name = "orth", tilewidth = 16, tileheight = 16,
          image = "tiles.png", imagewidth = 32, imageheight = 32, columns = 2, tilecount = 4 },
      },
      layers = {
        { type = "group", name = "World", visible = true, offsetx = 8, offsety = 4, layers = {
          { type = "tilelayer", name = "Chunked", width = 16, height = 16,
            chunks = { { x = 0, y = 0, width = 2, height = 2, data = { 1, 2, 3, 4 } } } },
        } },
      },
    }
  ]]
  local m, err = Tiled.load("maps/orth.lua", {
    read = function(p) if p == "maps/orth.lua" then return luaMap end return nil end,
    loadImage = function(p) return { path = p, getWidth = function() return 32 end, getHeight = function() return 32 end } end,
  })
  eq("lua tiled load no err", err, nil)
  eq("group flattened", #m.layers, 1)
  eq("group offset inherited", m.layers[1].offsetx, 8)
  eq("chunks preserved", #m.layers[1].chunks, 1)
  local ox, oy = m:tileToScreen(2, 3)
  eq("orth (2,3) x", ox, 32); eq("orth (2,3) y", oy, 48)
end

-- 5. g3d-mapedit files are rejected cleanly
do
  local g3d = 'return { format = "g3d-mapedit", version = 1, palette = {}, chunks = {} }'
  local t, err = Tiled.parse(g3d, "maps/demo.lua")
  eq("g3d-mapedit rejected", t, nil)
  ok("g3d-mapedit error message", err ~= nil)
end

print(("test_tiled: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
