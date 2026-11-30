-- tests/test_demo_project.lua : plain Lua, no LOVE needed (a mock `love` stands in).
-- Run (from the Monolith folder):   luajit tests/test_demo_project.lua     (texlua works too)
--
-- Covers my_projects/demo_project: the map reader, movement + walls, gems, enemies, win / lose, and main.lua
-- running against the REAL ultimate_ui template (menus, HUD, end-of-run screen, input) on a mock `love`,
-- plus the promise the tour in main.lua makes about BREAK_ON_PURPOSE.

local DIR = "my_projects/demo_project/"
package.path = "./?.lua;" .. DIR .. "?.lua;" .. DIR .. "?/init.lua;" .. package.path

local passed, failed = 0, 0
local function eq(name, got, want)
  if got == want then passed = passed + 1
  else
    failed = failed + 1
    print(("FAIL  %s\n   got:  %q\n   want: %q"):format(name, tostring(got), tostring(want)))
  end
end
local function ok(name, cond) eq(name, not not cond, true) end

------------------------------------------------------------------ mock love --
local drawCalls = 0
local keysDown = {}
local fsItems = { "demo_level.lua" }          -- what maps/ "contains" for the fallback test
local mapRoot = DIR                            -- where fs.load / fs.getInfo look

local function counted() return function() drawCalls = drawCalls + 1 end end
local fakeFont = setmetatable({ getHeight = function() return 16 end, getWidth = function(_, t) return #tostring(t) * 8 end },
  { __index = function() return function() return 0 end end })
local lastPrinted = {}                          -- every string the game printed in the last draw (to see what is on screen)
local function printer() return function(t) drawCalls = drawCalls + 1; lastPrinted[#lastPrinted + 1] = tostring(t) end end

local function ls(dir)                          -- real directory listing, so the template finds its fonts / sounds
  local out = {}
  local h = io.popen('ls "' .. mapRoot .. dir .. '" 2>/dev/null')
  if h then for l in h:lines() do out[#out + 1] = l end h:close() end
  return out
end

local mousePos = { 0, 0 }
local clock = 100                            -- the mock clock; the template's pop-in animations run on it
love = {
  filesystem = {
    getInfo = function(p)
      local f = io.open(mapRoot .. p, "rb")
      if f then local ok = f:read(0); f:close(); return { type = ok == nil and #ls(p) > 0 and "directory" or "file", size = 1 } end
      if #ls(p) > 0 then return { type = "directory" } end
    end,
    load = function(p) return loadfile(mapRoot .. p) end,
    read = function(p) local f = io.open(mapRoot .. p, "rb"); if not f then return nil end local d = f:read("*a"); f:close(); return d end,
    write = function() return true end,
    getDirectoryItems = function(d) if d == "maps" then return fsItems end return ls(d) end,
    getSaveDirectory = function() return "/tmp" end,
  },
  graphics = setmetatable({
    setBackgroundColor = function() end,
    newFont = function() return fakeFont end,
    getWidth = function() return 960 end, getHeight = function() return 600 end,
    getDimensions = function() return 960, 600 end,
    getFont = function() return fakeFont end,
    setFont = function() end, setColor = function() end,
    rectangle = counted(), circle = counted(), ellipse = counted(), polygon = counted(), line = counted(),
    print = printer(), printf = printer(),
  }, { __index = function() return function() return 0 end end }),
  keyboard = { isDown = function(...) for _, k in ipairs({ ... }) do if keysDown[k] then return true end end return false end },
  mouse = { getPosition = function() return mousePos[1], mousePos[2] end },
  window = { getFullscreen = function() return false end, setFullscreen = function() end },
  timer = { getTime = function() return clock end, getDelta = function() return 1 / 60 end },
  event = { quit = function() love.quit_called = true end },
  joystick = setmetatable({}, { __index = function() return function() return {} end end }),
  audio = setmetatable({}, { __index = function() return function() return nil end end }),
  sound = setmetatable({}, { __index = function() return function() return nil end end }),
  system = { getOS = function() return "Linux" end },
  image = setmetatable({}, { __index = function() return function() return nil end end }),
}

local Game = require("game")

local function freshMapFile() return assert(loadfile(DIR .. "maps/demo_level.lua"))() end

------------------------------------------------------------------ the map --
do
  local level, why = Game.load()
  ok("load: the shipped map reads (" .. tostring(why) .. ")", level)
  eq("load: remembers its path", level.path, "maps/demo_level.lua")
  eq("parse: 7 gems", #level.gems, 7)
  eq("parse: 2 enemy spawns", #level.spawns, 2)
  eq("parse: 4 patrol waypoints", #level.patrol, 4)
  eq("parse: start x", level.start.x, 3.5)
  eq("parse: start y", level.start.y, 5.5)
  eq("parse: width", level.maxX - level.minX + 1, 26)
  eq("parse: height", level.maxY - level.minY + 1, 15)
  local walls, decos = 0, 0
  for _ in pairs(level.wall) do walls = walls + 1 end
  for _ in pairs(level.deco) do decos = decos + 1 end
  ok("parse: walls found", walls > 60)
  eq("parse: the non-solid Bush tile is decoration, not a wall", decos, 1)
  local kinds = {}
  for _, s in ipairs(level.spawns) do kinds[s.kind] = true end
  ok("parse: a guard and a slime", kinds.guard and kinds.slime)

  -- patrol waypoints come back sorted by "order", whatever order they were placed in
  local m = freshMapFile()
  local wps = {}
  for _, e in ipairs(m.entities) do if e.type == "waypoint" then wps[#wps + 1] = e end end
  wps[1].props.order, wps[4].props.order = 4, 1
  local l2 = Game.parse(m)
  for i = 1, 4 do eq("parse: waypoint " .. i .. " in order", l2.patrol[i].order, i) end

  -- every gem and enemy can be reached on foot (cell flood fill from the start)
  local seen, q, qi = {}, { { math.floor(level.start.x), math.floor(level.start.y) } }, 1
  local function key(x, y) return (x + 2048) * 4096 + (y + 2048) end
  seen[key(q[1][1], q[1][2])] = true
  while qi <= #q do
    local x, y = q[qi][1], q[qi][2]; qi = qi + 1
    for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
      local nx, ny = x + d[1], y + d[2]
      local k = key(nx, ny)
      if not seen[k] and level.floor[k] and not level.wall[k] then seen[k] = true; q[#q + 1] = { nx, ny } end
    end
  end
  for i, g in ipairs(level.gems) do ok("reach: gem " .. i, seen[key(math.floor(g.x), math.floor(g.y))]) end
  for i, s in ipairs(level.spawns) do ok("reach: spawn " .. i, seen[key(math.floor(s.x), math.floor(s.y))]) end

  -- bad maps give a reason instead of crashing
  local _, e1 = Game.parse({})
  ok("parse: not a map -> reason", e1 and e1:find("not a Monolith map"))
  local noStart = freshMapFile()
  for i = #noStart.entities, 1, -1 do if noStart.entities[i].type == "player_start" then table.remove(noStart.entities, i) end end
  local _, e2 = Game.parse(noStart)
  ok("parse: missing player_start -> reason", e2 and e2:find("player_start"))
  local empty = freshMapFile(); empty.chunks = {}
  local _, e3 = Game.parse(empty)
  ok("parse: no blocks -> reason", e3 and e3:find("no blocks"))

  -- fallback: demo_level.lua gone -> the first .lua in maps/ is used
  Game.MAP_PATH = "maps/does_not_exist.lua"
  local fb = Game.load()
  ok("load: falls back to the first map in maps/", fb and fb.path == "maps/demo_level.lua")
  fsItems = {}
  local nomap, why2 = Game.load()
  ok("load: nothing in maps/ -> nil + a hint about the Map tool", nomap == nil and why2:find("Map tool") or why2:find("Alt%+2"))
  fsItems = { "demo_level.lua" }
  Game.MAP_PATH = "maps/demo_level.lua"
end

------------------------------------------------------------- the simulation --
local level = Game.load()

do -- walls stop you, and you slide along them
  local w = Game.new(level)
  for _ = 1, 600 do Game.update(w, 1 / 60, -1, 0) end              -- ten seconds pushing left
  ok("walls: cannot walk through the left wall", w.player.x >= 1 + Game.PLAYER_SIZE - 1e-6)
  ok("walls: but you did get to it", w.player.x < 1.5)
  local y0 = w.player.y
  for _ = 1, 30 do Game.update(w, 1 / 60, -1, 1) end               -- push into the wall and up: slides up
  ok("walls: sliding along a wall", w.player.y > y0 and w.player.x >= 1 + Game.PLAYER_SIZE - 1e-6)

  local before = { w.player.x, w.player.y }
  Game.update(w, 1 / 60, 0, 0)
  ok("steer: no input, no movement", w.player.x == before[1] and w.player.y == before[2])

  local a, b = Game.new(level), Game.new(level)
  Game.update(a, 0.1, 1, 0); Game.update(b, 0.1, 1, 1)
  local da = a.player.x - level.start.x
  local db = math.sqrt((b.player.x - level.start.x) ^ 2 + (b.player.y - level.start.y) ^ 2)
  ok("steer: diagonals are not faster", math.abs(da - db) < 1e-6)
end

do -- gems and winning
  local w = Game.new(level)
  eq("gems: all there at the start", Game.gemsLeft(w), 7)
  local g = w.gems[1]
  w.player.x, w.player.y = g.x, g.y
  Game.update(w, 1 / 60, 0, 0)
  eq("gems: touching one collects it", Game.gemsLeft(w), 6)
  eq("gems: and scores its amount", w.score, 10)
  eq("gems: not won yet", w.status, "playing")
  for i = #w.gems, 1, -1 do w.player.x, w.player.y = w.gems[i].x, w.gems[i].y; Game.update(w, 1 / 60, 0, 0) end
  eq("gems: collecting all wins", w.status, "won")
  eq("gems: full score", w.score, 70)
  local t = w.time
  Game.update(w, 1, 1, 0)
  eq("won: the world stops", w.time, t)
end

do -- enemies hurt, with a protected moment, then game over
  local w = Game.new(level)
  w.enemies = { { x = w.player.x, y = w.player.y, kind = "slime", angle = 0 } }
  Game.update(w, 1 / 60, 0, 0)
  eq("hurt: a touch costs a life", w.lives, Game.LIVES - 1)
  ok("hurt: and sends you back to the start", w.player.x == level.start.x and w.player.y == level.start.y)
  w.enemies[1].x, w.enemies[1].y = w.player.x, w.player.y
  Game.update(w, 1 / 60, 0, 0)
  eq("hurt: no second hit while protected", w.lives, Game.LIVES - 1)
  for _ = 1, 120 do w.hurt = 0; w.enemies[1].x, w.enemies[1].y = w.player.x, w.player.y; Game.update(w, 1 / 60, 0, 0); if w.status ~= "playing" then break end end
  eq("hurt: out of lives is game over", w.status, "lost")
  eq("hurt: lives bottom out at 0", w.lives, 0)
end

do -- the guard walks the patrol route, in order, looping
  local w = Game.new(level)
  local guard
  for _, e in ipairs(w.enemies) do if e.kind == "guard" then guard = e end end
  ok("guard: has a route to follow", guard and guard.target)
  w.player.x, w.player.y = level.start.x, level.start.y
  local visited, last = {}, guard.target
  for _ = 1, 60 * 40 do                                   -- forty seconds
    w.hurt = 99                                           -- stay out of it: just watch the guard
    Game.update(w, 1 / 60, 0, 0)
    if guard.target ~= last then visited[#visited + 1] = last; last = guard.target end
  end
  ok("guard: reached many waypoints", #visited >= 8)
  local inOrder = true
  for i = 2, #visited do if visited[i] ~= visited[i - 1] % 4 + 1 then inOrder = false end end
  ok("guard: ... in order and looping", inOrder)
end

do -- the slime wanders but never ends up in a wall or outside the map
  math.randomseed(12345)
  local w = Game.new(level)
  local slime
  for _, e in ipairs(w.enemies) do if e.kind == "slime" then slime = e end end
  local sx, sy = slime.x, slime.y
  local moved, bad = false, 0
  for _ = 1, 60 * 90 do
    w.hurt = 99
    Game.update(w, 1 / 60, 0, 0)
    if slime.x ~= sx or slime.y ~= sy then moved = true end
    local function key(x, y) return (math.floor(x) + 2048) * 4096 + (math.floor(y) + 2048) end
    if level.wall[key(slime.x, slime.y)] then bad = bad + 1 end
  end
  ok("slime: moves", moved)
  eq("slime: never inside a wall", bad, 0)
  ok("slime: stays inside the map", slime.x > level.minX and slime.x < level.maxX + 1 and slime.y > level.minY and slime.y < level.maxY + 1)
end

do -- no guard route in the map: guards fall back to wandering instead of crashing
  local m = freshMapFile()
  for i = #m.entities, 1, -1 do if m.entities[i].type == "waypoint" then table.remove(m.entities, i) end end
  local l = Game.parse(m)
  local w = Game.new(l)
  for _ = 1, 120 do Game.update(w, 1 / 60, 0, 0) end
  eq("no route: still running", w.status == "playing" or w.status == "lost", true)
end

-------------------------------------------------------------------- main.lua --
local function loadMain(src)
  src = src or assert(io.open(DIR .. "main.lua", "rb")):read("*a")
  love.load, love.update, love.draw, love.keypressed, love.mousepressed, love.gamepadpressed = nil, nil, nil, nil, nil, nil
  for name in pairs(package.loaded) do if name == "ultimate_ui" or name:match("^ultimate_ui%.") then package.loaded[name] = nil end end
  local chunk = assert(load(src, "@main.lua"))
  chunk()
end

-- spy on Game.update so the test can reach the run main.lua keeps private
local captured
do
  local real = Game.update
  Game.update = function(w, ...) captured = w; return real(w, ...) end
end

local function frame(n)
  for _ = 1, n or 1 do clock = clock + 1 / 60; love.update(1 / 60) end
  -- draw ~1.2 s of frames without updating, so the template's pop-in animations have finished (they restart
  -- whenever a screen was not drawn for a moment); only the last frame's text is kept
  for _ = 1, 72 do clock = clock + 1 / 60; drawCalls = 0; lastPrinted = {}; love.draw() end
end
local function saw(text)
  for _, t in ipairs(lastPrinted) do if t:find(text, 1, true) then return true end end
  return false
end
-- click the middle of the n-th button of a centred stack of `count` buttons (960 x 600 window, uiScale 600/1080)
local function clickRow(n, count)
  local scale = 600 / 1080
  local bh, spacing = math.floor(60 * scale), math.floor(20 * scale)
  local total = count * bh + (count - 1) * spacing
  love.mousepressed(480, math.floor(300 - total / 2) + (n - 1) * (bh + spacing) + bh / 2, 1)
end

do
  loadMain()
  love.load()
  frame(2)
  ok("main: the Ultimate UI main menu is up (title + PLAY)", saw("G E M   R U N") and saw("P L A Y"))
  ok("main: ... and there is no hand-drawn title screen", not saw("press SPACE to play") and not saw("GEM RUN"))

  clickRow(1, 3)                                          -- PLAY
  frame()
  ok("main: PLAY goes straight into the game (no loading screen, no 'press space')", not saw("LOADING") and not saw("P L A Y"))
  ok("main: the level is drawn", drawCalls > 150)
  ok("main: HUD comes from ultimate_ui: title", saw("G E M   R U N"))
  ok("main: HUD: gems", saw("GEMS:  0 / 7"))
  ok("main: HUD: score", saw("SCORE:  0"))
  ok("main: HUD: lives", saw("LIVES:  3 / 3"))
  ok("main: HUD: time", saw("TIME:"))
  ok("main: no hand-drawn HUD text left", not saw("GEMS 0 / 7") and not saw("SCORE 0"))

  local x0 = captured.player.x
  keysDown.d = true                                       -- the keys bound in Settings > Keyboard (D = right) drive the player
  frame(20)
  keysDown.d = nil
  ok("main: the bound keyboard keys move the player", captured.player.x > x0)
  keysDown.up = true; local y0 = captured.player.y; frame(5); keysDown.up = nil
  ok("main: the arrow keys still work", captured.player.y > y0)
  ok("main: HUD time ticks while playing", not saw("TIME:  0.0"))

  love.keypressed("escape")                               -- the template's pause menu
  frame()
  ok("main: Esc opens the Ultimate UI pause menu", saw("PAUSED") and saw("RESUME"))
  local px = captured.player.x
  keysDown.d = true; frame(20); keysDown.d = nil
  eq("main: the game is frozen while paused", captured.player.x, px)
  love.keypressed("escape")
  frame()
  ok("main: Esc again resumes", not saw("PAUSED"))
  love.keypressed("p"); frame()
  ok("main: P pauses too", saw("PAUSED"))
  clickRow(2, 3)                                          -- SETTINGS
  frame()
  ok("main: pause > SETTINGS opens the template's settings page", saw("S E T T I N G S") or saw("SETTINGS"))
  love.keypressed("escape"); love.keypressed("escape")    -- back to the pause menu, then resume
  frame()
  ok("main: ... and Esc walks back out to the game", not saw("PAUSED") and not saw("SETTINGS"))

  -- restart key
  captured.score = 50
  love.keypressed("r")
  frame()
  eq("main: R restarts the run", captured.score, 0)

  -- winning: the Ultimate UI end-of-run screen
  captured.gems = {}
  frame(2)
  ok("main: collecting everything shows the end-of-run screen", saw("YOU GOT THEM ALL") and saw("PLAY AGAIN") and saw("EXIT TO MENU"))
  ok("main: ... with the score line", saw("score 0"))
  clickRow(1, 2)                                          -- PLAY AGAIN
  frame()
  ok("main: PLAY AGAIN starts a new run at once", saw("GEMS:  0 / 7") and not saw("YOU GOT THEM ALL"))

  -- losing
  captured.lives = 1
  captured.hurt = 0
  captured.enemies = { { x = captured.player.x, y = captured.player.y, kind = "slime", angle = 0 } }
  frame(2)
  ok("main: out of lives shows GAME OVER", saw("GAME OVER") and saw("gems still out there"))
  love.keypressed("space"); frame()
  ok("main: Space on the end screen plays again", saw("GEMS:  0 / 7"))
  captured.gems = {}; frame(2)
  love.keypressed("escape"); frame()
  ok("main: Esc on the end screen returns to the main menu", saw("P L A Y") and saw("S E T T I N G S"))
  clickRow(3, 3)                                          -- EXIT
  ok("main: EXIT quits the game", love.quit_called)
  love.quit_called = nil

  -- gamepad: start on the main menu, A on PLAY
  frame()
  love.gamepadpressed(nil, "a")
  frame()
  ok("main: gamepad A on PLAY starts the game", saw("GEMS:"))

  -- a long run through the real update + draw loop
  for _ = 1, 60 * 20 do clock = clock + 1 / 60; love.update(1 / 60); love.draw() end
  ok("main: long run survives update + draw", true)

  -- a map problem shows a message on the end screen instead of crashing
  fsItems = {}
  Game.MAP_PATH = "maps/gone.lua"
  love.keypressed("r")
  frame()
  ok("main: a missing map is a screen, not a crash", saw("COULD NOT LOAD THE MAP") and saw("Map tool"))
  fsItems = { "demo_level.lua" }; Game.MAP_PATH = "maps/demo_level.lua"
  love.keypressed("space"); frame()
  ok("main: ... and fixing it then playing again works", saw("GEMS:"))
end

do -- the tour: "set BREAK_ON_PURPOSE to true ... the Console shows a main.lua:NN line"
  local src = assert(io.open(DIR .. "main.lua", "rb")):read("*a")
  ok("tour: the flag ships as false", src:find("local BREAK_ON_PURPOSE = false", 1, true))
  local broken = src:gsub("local BREAK_ON_PURPOSE = false", "local BREAK_ON_PURPOSE = true", 1)
  loadMain(broken)
  love.load()
  local good, err = pcall(love.update, 1 / 60)
  ok("tour: flipping the flag crashes the game", not good)
  local line = tostring(err):match("^main%.lua:(%d+):")
  ok("tour: the error names main.lua:NN (clickable in the Console)", line)
  local lineNo, n = tonumber(line), 0
  for l in (src .. "\n"):gmatch("(.-)\n") do
    n = n + 1
    if n == lineNo then ok("tour: ... and NN is the oops.boom line", l:find("oops.boom", 1, true)) end
  end
  loadMain()                                              -- leave the real one loaded
end

-------------------------------------------------------------------- the files --
do
  local f = io.open(DIR .. "main.lua", "rb"); ok("project: main.lua exists (a project is a folder with main.lua)", f); if f then f:close() end
  f = io.open(DIR .. "game.lua", "rb"); ok("project: game.lua exists", f); if f then f:close() end

  -- conf.lua parses the way Monolith's Project view reads it
  love.graphics = love.graphics
  local Project = require("suite.project")
  local text = assert(io.open(DIR .. "conf.lua", "rb")):read("*a")
  local conf, err = Project.parseConf(text)
  ok("project: conf.lua parses (" .. tostring(err) .. ")", conf)
  eq("project: conf title", conf and conf.title, "Gem Run (Monolith demo)")
  eq("project: conf width", conf and conf.width, 960)
end

print(("\n%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
