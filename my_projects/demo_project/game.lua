-- game.lua : the WORLD of the Monolith demo ("Gem Run").
--
-- main.lua owns the window and wires up the Ultimate UI menus / HUD. This file owns the level: it loads a map made
-- with Monolith's Map tool, moves the player and the enemies, and draws the playfield.
--
--   Game.load()            find + read a map from maps/  ->  level   (or nil, "why not")
--   Game.new(level)        a fresh run on that level     ->  world
--   Game.update(w, dt, dx, dy)     dx / dy = -1, 0 or 1  (where the player is steering)
--   Game.draw(w, x, y, w, h)       draw the playfield inside that rectangle
--
-- What the game reads from the map (everything you can place in the Map tool, Alt+2):
--   player_start             where you begin                      (required)
--   pickup                   a gem; its "amount" prop is the score it is worth
--   enemy_spawn              "enemy" prop = "guard"  -> patrols the waypoints of route "patrol"
--                            "enemy" prop = anything else (say "slime") -> wanders and bounces off walls
--   waypoint                 route = "patrol", order = 1, 2, 3 ...  (the guard walks them in order, then loops)
--   blocks on the player's layer (z of player_start)   walls (unless the tile type is not "solid")
--   blocks one layer below                              the floor
--
-- TRY THIS: change a number in the TUNING block, then press Ctrl+F5 in Monolith to restart the game.

local Game = {}

---------------------------------------------------------------- TUNING --
Game.MAP_PATH     = "maps/demo_level.lua"   -- tried first; otherwise the first map found in maps/
Game.LIVES        = 3
Game.PLAYER_SPEED = 4.5     -- tiles per second
Game.GUARD_SPEED  = 2.2
Game.SLIME_SPEED  = 1.6
Game.HURT_PAUSE   = 1.5     -- seconds you cannot be hurt again after a hit
Game.PLAYER_SIZE  = 0.32    -- half width of the player, in tiles (smaller = easier to squeeze past corners)

local floor, min, max, sqrt = math.floor, math.min, math.max, math.sqrt
local CHUNK = 16            -- the map format stores blocks in 16 x 16 x 16 chunks

------------------------------------------------------------ reading maps --

-- Visit every block of a map file as visit(x, y, z, paletteId).
-- A chunk is a run-length list { count, id, count, id, ... } over 4096 cells (x fastest, then y, then z).
local function eachBlock(map, visit)
  for _, ch in ipairs(map.chunks or {}) do
    local cx, cy, cz, runs = ch[1], ch[2], ch[3], ch[4]
    local at = 0
    for i = 1, #runs, 2 do
      local count, id = runs[i], runs[i + 1]
      if id ~= 0 then
        for k = at, at + count - 1 do
          visit(cx * CHUNK + k % CHUNK, cy * CHUNK + floor(k / CHUNK) % CHUNK, cz * CHUNK + floor(k / (CHUNK * CHUNK)), id)
        end
      end
      at = at + count
    end
  end
end

local function key(x, y) return (x + 2048) * 4096 + (y + 2048) end

-- map table (what a maps/*.lua file returns) -> level, or nil + reason
function Game.parse(map)
  if type(map) ~= "table" or map.format ~= "g3d-mapedit" then return nil, "that file is not a Monolith map" end

  local start
  for _, e in ipairs(map.entities or {}) do
    if e.type == "player_start" then start = e; break end
  end
  if not start then return nil, "the map has no player_start (Map tool: Entities > player_start)" end

  local level = {
    name = map.name or "map", start = { x = start.x, y = start.y },
    wall = {}, deco = {}, floor = {},            -- cell key -> true / color
    gems = {}, spawns = {}, patrol = {},
    minX = math.huge, maxX = -math.huge, minY = math.huge, maxY = -math.huge,
  }
  local wallZ = floor(start.z)

  eachBlock(map, function(x, y, z, id)
    local tile = map.palette and map.palette[id]
    if not tile or (z ~= wallZ and z ~= wallZ - 1) then return end
    local color = tile.color or { 0.5, 0.5, 0.5 }
    if z == wallZ then
      if tile.solid == false then level.deco[key(x, y)] = color else level.wall[key(x, y)] = color end
    else
      level.floor[key(x, y)] = color
    end
    level.minX, level.maxX = min(level.minX, x), max(level.maxX, x)
    level.minY, level.maxY = min(level.minY, y), max(level.maxY, y)
  end)
  if level.minX > level.maxX then return nil, "the map has no blocks on the player's layer" end

  for _, e in ipairs(map.entities or {}) do
    local p = e.props or {}
    if e.type == "pickup" then
      level.gems[#level.gems + 1] = { x = e.x, y = e.y, amount = p.amount or 1 }
    elseif e.type == "enemy_spawn" then
      level.spawns[#level.spawns + 1] = { x = e.x, y = e.y, kind = p.enemy or "slime", count = max(1, floor(p.count or 1)) }
    elseif e.type == "waypoint" and p.route == "patrol" then
      level.patrol[#level.patrol + 1] = { x = e.x, y = e.y, order = p.order or 1, n = #level.patrol }
    end
  end
  -- waypoints run in "order"; two with the same order keep the order they were placed in
  table.sort(level.patrol, function(a, b) if a.order ~= b.order then return a.order < b.order end return a.n < b.n end)
  return level
end

-- read maps/demo_level.lua (or the first map in maps/) from the game's folder
function Game.load()
  local fs = love.filesystem
  local path = Game.MAP_PATH
  if not fs.getInfo(path) then
    path = nil
    local items = fs.getDirectoryItems("maps")
    table.sort(items)
    for _, name in ipairs(items) do
      if name:match("%.lua$") then path = "maps/" .. name; break end
    end
  end
  if not path then return nil, "no map found in maps/  (open the Map tool with Alt+2, build one, press Ctrl+S)" end

  local chunk, err = fs.load(path)
  if not chunk then return nil, path .. ": " .. tostring(err) end
  local ok, map = pcall(chunk)
  if not ok then return nil, path .. ": " .. tostring(map) end
  local level, why = Game.parse(map)
  if not level then return nil, path .. ": " .. why end
  level.path = path
  return level
end

------------------------------------------------------------------- world --

-- a fresh run on a level
function Game.new(level)
  local w = {
    level = level, time = 0, score = 0, lives = Game.LIVES, hurt = 0, status = "playing",
    player = { x = level.start.x, y = level.start.y },
    gems = {}, enemies = {}, gemsTotal = #level.gems,
  }
  for i, g in ipairs(level.gems) do w.gems[i] = { x = g.x, y = g.y, amount = g.amount } end
  for _, s in ipairs(level.spawns) do
    for i = 1, s.count do
      local e = { x = s.x, y = s.y, kind = s.kind, angle = math.random() * math.pi * 2 }
      if s.kind == "guard" and #level.patrol > 0 then
        local best, bd = 1, math.huge                       -- start with the waypoint nearest the spawn
        for n, p in ipairs(level.patrol) do
          local d = (p.x - s.x) ^ 2 + (p.y - s.y) ^ 2
          if d < bd then best, bd = n, d end
        end
        e.target = best
      end
      w.enemies[#w.enemies + 1] = e
    end
  end
  return w
end

function Game.gemsLeft(w) return #w.gems end

-- is a player-sized box centred on (x, y) inside a wall?
local function blocked(level, x, y, r)
  for _, px in ipairs({ x - r, x + r }) do
    for _, py in ipairs({ y - r, y + r }) do
      if level.wall[key(floor(px), floor(py))] then return true end
    end
  end
  return false
end

-- move one axis at a time, so you slide along walls instead of sticking to them
local function move(level, o, dx, dy, r, onHit)
  if not blocked(level, o.x + dx, o.y, r) then o.x = o.x + dx elseif onHit then onHit(o) end
  if not blocked(level, o.x, o.y + dy, r) then o.y = o.y + dy elseif onHit then onHit(o) end
end

local function newHeading(e) e.angle = math.random() * math.pi * 2 end

local function updateEnemy(level, e, dt)
  if e.target then                                          -- guard: walk the patrol route, ignoring walls
    local p = level.patrol[e.target]
    local dx, dy = p.x - e.x, p.y - e.y
    local d = sqrt(dx * dx + dy * dy)
    local step = Game.GUARD_SPEED * dt
    if d > 0 then e.fx, e.fy = dx / d, dy / d end            -- which way it looks (drawing only)
    if d <= step then
      e.x, e.y = p.x, p.y
      e.target = e.target % #level.patrol + 1
    else
      e.x, e.y = e.x + dx / d * step, e.y + dy / d * step
    end
  else                                                      -- slime: wander, pick a new heading on a wall
    local s = Game.SLIME_SPEED * dt
    e.fx, e.fy = math.cos(e.angle), math.sin(e.angle)
    move(level, e, e.fx * s, e.fy * s, 0.35, newHeading)
  end
end

function Game.update(w, dt, dx, dy)
  if w.status ~= "playing" then return end
  local level, p = w.level, w.player
  w.time = w.time + dt
  w.hurt = max(0, w.hurt - dt)

  -- steer (diagonals are not faster)
  local len = sqrt(dx * dx + dy * dy)
  if len > 0 then
    local s = Game.PLAYER_SPEED * dt / len
    move(level, p, dx * s, dy * s, Game.PLAYER_SIZE)
    p.fx, p.fy = dx / len, dy / len                         -- which way the player looks (drawing only)
  end

  -- gems
  for i = #w.gems, 1, -1 do
    local g = w.gems[i]
    if (g.x - p.x) ^ 2 + (g.y - p.y) ^ 2 < 0.45 ^ 2 then
      w.score = w.score + g.amount
      table.remove(w.gems, i)
    end
  end
  if #w.gems == 0 and w.gemsTotal > 0 then w.status = "won"; return end

  -- enemies
  for _, e in ipairs(w.enemies) do
    updateEnemy(level, e, dt)
    if w.hurt <= 0 and (e.x - p.x) ^ 2 + (e.y - p.y) ^ 2 < 0.55 ^ 2 then
      w.lives = w.lives - 1
      w.hurt = Game.HURT_PAUSE
      p.x, p.y = level.start.x, level.start.y               -- back to the start
      if w.lives <= 0 then w.status = "lost"; return end
    end
  end
end

------------------------------------------------------------------ drawing --

local function shade(c, k, a) return { min(1, c[1] * k), min(1, c[2] * k), min(1, c[3] * k), a or 1 } end

-- two eyes on a body centred at (x, y), looking along (fx, fy) (screen y points down, so flip the map's y)
local function eyes(lg, x, y, r, fx, fy, spread, white, pupil)
  fx, fy = fx or 0, -(fy or -0.3)
  local px, py = -fy, fx                                    -- sideways
  for side = -1, 1, 2 do
    local ex, ey = x + fx * r * 0.35 + px * side * spread, y + fy * r * 0.35 + py * side * spread
    lg.setColor(white); lg.circle("fill", ex, ey, r * 0.3)
    lg.setColor(pupil); lg.circle("fill", ex + fx * r * 0.12, ey + fy * r * 0.12, r * 0.15)
  end
end

function Game.draw(w, x, y, width, height)
  local lg, level = love.graphics, w.level
  local cols, rows = level.maxX - level.minX + 1, level.maxY - level.minY + 1
  local S = max(4, floor(min(width / cols, height / rows)))      -- pixels per tile
  local ox, oy = x + floor((width - cols * S) / 2), y + floor((height - rows * S) / 2)
  local t = w.time

  -- world -> screen. The map's y axis points UP (like the Map tool), the screen's points down.
  local function sx(wx) return ox + (wx - level.minX) * S end
  local function sy(wy) return oy + (level.maxY + 1 - wy) * S end

  -- a soft drop shadow under the whole playfield
  lg.setColor(0, 0, 0, 0.35); lg.rectangle("fill", ox + S * 0.2, oy + S * 0.25, cols * S, rows * S, S * 0.3)

  -- floor: a quiet checkerboard so movement reads
  for cy = level.minY, level.maxY do
    for cx = level.minX, level.maxX do
      local c = level.floor[key(cx, cy)]
      if c then
        lg.setColor(shade(c, (cx + cy) % 2 == 0 and 0.62 or 0.55))
        lg.rectangle("fill", sx(cx), sy(cy + 1), S, S)
      end
    end
  end

  -- the guards' patrol route, drawn faintly on the floor
  if #level.patrol > 1 then
    lg.setColor(1, 1, 1, 0.10)
    for i, p in ipairs(level.patrol) do
      local q = level.patrol[i % #level.patrol + 1]
      local steps = max(2, floor(sqrt((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2) * 2))
      for k = 0, steps - 1 do
        local f = k / steps
        lg.circle("fill", sx(p.x + (q.x - p.x) * f), sy(p.y + (q.y - p.y) * f), S * 0.045)
      end
    end
  end

  -- decorations (bushes) and walls
  for cy = level.minY, level.maxY do
    for cx = level.minX, level.maxX do
      local k = key(cx, cy)
      local c = level.deco[k]
      if c then
        local bx, by = sx(cx) + S / 2, sy(cy + 1) + S / 2
        lg.setColor(0, 0, 0, 0.25); lg.ellipse("fill", bx, by + S * 0.28, S * 0.36, S * 0.12)
        lg.setColor(shade(c, 0.8)); lg.circle("fill", bx, by + S * 0.04, S * 0.36)
        lg.setColor(shade(c, 1.1)); lg.circle("fill", bx - S * 0.08, by - S * 0.06, S * 0.26)
      end
      c = level.wall[k]
      if c then
        local px, py = sx(cx), sy(cy + 1)
        lg.setColor(0, 0, 0, 0.30); lg.rectangle("fill", px + S * 0.08, py + S * 0.14, S, S, S * 0.12)   -- shadow
        lg.setColor(shade(c, 0.62)); lg.rectangle("fill", px, py, S, S, S * 0.12)                         -- side
        lg.setColor(c);              lg.rectangle("fill", px, py, S, S * 0.84, S * 0.12)                  -- lit top
        lg.setColor(shade(c, 1.25, 0.55)); lg.rectangle("fill", px + S * 0.08, py + S * 0.07, S * 0.84, S * 0.1, S * 0.05)
      end
    end
  end

  -- gems: glow, shadow, a two-tone cut diamond, a little sparkle
  for i, g in ipairs(w.gems) do
    local bob = math.sin(t * 3 + i) * S * 0.05
    local gx, gy = sx(g.x), sy(g.y) + bob
    local r = S * 0.27
    lg.setColor(0, 0, 0, 0.25); lg.ellipse("fill", sx(g.x), sy(g.y) + S * 0.3, r * 0.8, r * 0.28)
    lg.setColor(0.35, 0.85, 1, 0.14 + 0.05 * math.sin(t * 4 + i)); lg.circle("fill", gx, gy, r * 1.9)
    lg.setColor(0.25, 0.65, 0.95);  lg.polygon("fill", gx, gy - r, gx + r * 0.8, gy, gx, gy + r, gx - r * 0.8, gy)
    lg.setColor(0.55, 0.95, 1);     lg.polygon("fill", gx, gy - r, gx - r * 0.8, gy, gx, gy)
    lg.setColor(1, 1, 1, 0.85);     lg.polygon("fill", gx - r * 0.1, gy - r * 0.7, gx - r * 0.45, gy - r * 0.1, gx - r * 0.1, gy - r * 0.1)
    local tw = max(0, math.sin(t * 2.2 + i * 1.7))
    lg.setColor(1, 1, 1, tw * 0.9); lg.circle("fill", gx + r * 0.7, gy - r * 0.8, S * 0.03 + S * 0.03 * tw)
  end

  -- enemies: guards are red armoured squares, slimes are green blobs
  for _, e in ipairs(w.enemies) do
    local ex, ey = sx(e.x), sy(e.y)
    lg.setColor(0, 0, 0, 0.3); lg.ellipse("fill", ex, ey + S * 0.3, S * 0.34, S * 0.11)
    if e.target then
      local r = S * 0.34
      lg.setColor(0.55, 0.12, 0.14); lg.rectangle("fill", ex - r, ey - r, r * 2, r * 2, S * 0.1)
      lg.setColor(0.92, 0.28, 0.28); lg.rectangle("fill", ex - r, ey - r, r * 2, r * 1.75, S * 0.1)
      lg.setColor(1, 0.6, 0.55, 0.6); lg.rectangle("fill", ex - r * 0.8, ey - r * 0.85, r * 1.6, r * 0.22, S * 0.05)
      eyes(lg, ex, ey, r, e.fx, e.fy, r * 0.42, { 1, 1, 1 }, { 0.25, 0.05, 0.05 })
    else
      local sq = 1 + 0.08 * math.sin(t * 6 + e.angle * 3)                  -- breathing squish
      local rx, ry = S * 0.36 * sq, S * 0.32 / sq
      lg.setColor(0.25, 0.6, 0.2);  lg.ellipse("fill", ex, ey + S * 0.04, rx, ry)
      lg.setColor(0.45, 0.85, 0.35); lg.ellipse("fill", ex, ey - S * 0.02, rx * 0.92, ry * 0.88)
      lg.setColor(0.75, 1, 0.6, 0.55); lg.ellipse("fill", ex - rx * 0.3, ey - ry * 0.45, rx * 0.28, ry * 0.18)
      eyes(lg, ex, ey, S * 0.3, e.fx, e.fy, S * 0.1, { 1, 1, 1 }, { 0.05, 0.2, 0.05 })
    end
  end

  -- player: blinks (with a red ring) while you are protected after a hit
  if w.hurt <= 0 or floor(t * 10) % 2 == 0 then
    local px, py = sx(w.player.x), sy(w.player.y)
    local r = S * Game.PLAYER_SIZE * 1.25
    lg.setColor(0, 0, 0, 0.3); lg.ellipse("fill", px, py + r * 0.95, r * 0.95, r * 0.34)
    lg.setColor(0.85, 0.6, 0.12); lg.circle("fill", px, py, r)
    lg.setColor(1, 0.85, 0.3);    lg.circle("fill", px, py - r * 0.06, r * 0.92)
    lg.setColor(1, 0.95, 0.7, 0.6); lg.circle("fill", px - r * 0.3, py - r * 0.35, r * 0.28)
    eyes(lg, px, py, r, w.player.fx, w.player.fy, r * 0.36, { 1, 1, 1 }, { 0.2, 0.15, 0.05 })
    if w.hurt > 0 then lg.setColor(1, 0.3, 0.3, 0.7); lg.circle("line", px, py, r * 1.35) end
  end
end

return Game
