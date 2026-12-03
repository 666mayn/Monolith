-- tests/test_hotagent.lua : libs/hotagent.lua, the live-reload agent a game requires.
-- Real files in a temp folder, a mocked `love`. Run with LuaJIT (the runtime LÖVE uses):
--   luajit tests/test_hotagent.lua        (from the Monolith folder)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1
  else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end
local function has(n, text, needle) ok(n .. " (" .. tostring(needle) .. ")", tostring(text):find(needle, 1, true)) end

------------------------------------------------------------------------------------------ mock LOVE --
local ROOT = "/tmp/monolith_hot_test"
os.execute(("rm -rf %s && mkdir -p %s/lib"):format(ROOT, ROOT))
local FILES, MT, clockN = {}, {}, 0
local function read(rel) local f = io.open(ROOT .. "/" .. rel, "rb"); if not f then return nil end local s = f:read("*a"); f:close(); return s end
-- write a file; `sameSecond` keeps its modtime (and so exercises the content comparison)
local function put(rel, text, sameSecond)
  local f = assert(io.open(ROOT .. "/" .. rel, "wb")); f:write(text); f:close()
  FILES[rel] = true
  if not (sameSecond and MT[rel]) then clockN = clockN + 1; MT[rel] = os.time() + clockN end
end

local drawn = {}
local function noop() end
love = {
  filesystem = {
    getInfo = function(rel)
      if FILES[rel] then return { type = "file", modtime = MT[rel], size = #read(rel) } end
      for k in pairs(FILES) do if k:sub(1, #rel + 1) == rel .. "/" then return { type = "directory" } end end
    end,
    getDirectoryItems = function(dir)
      local seen, list = {}, {}
      for k in pairs(FILES) do
        local rest = dir == "" and k or (k:sub(1, #dir + 1) == dir .. "/" and k:sub(#dir + 2))
        if rest then
          local first = rest:match("^[^/]+")
          if not seen[first] then seen[first] = true; list[#list + 1] = first end
        end
      end
      table.sort(list); return list
    end,
    read = read,
  },
  graphics = setmetatable({
    newFont = function() return { getWrap = function(_, t) return 100, { t } end, getHeight = function() return 12 end } end,
    printf = function(t) drawn[#drawn + 1] = t end,
    getWidth = function() return 800 end,
    getStackDepth = function() return 0 end,
  }, { __index = function() return noop end }),
}
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. package.path

local LOG = {}
local function logText() return table.concat(LOG, "\n") end
local function clearLog() for i = #LOG, 1, -1 do LOG[i] = nil end end

------------------------------------------------------------------------------------------ inert by default --
local realRequire = require
local defaultUpdate = function() end
love.update = defaultUpdate
package.loaded.hotagent = nil
local Inert = dofile("libs/hotagent.lua")
eq("not switched on: inactive", Inert.active, false)
eq("not switched on: love.update untouched", rawget(love, "update"), defaultUpdate)
eq("not switched on: require untouched", require, realRequire)
eq("not switched on: no metatable on love", getmetatable(love), nil)
love.update = nil

------------------------------------------------------------------------------------------ project --
local PLAYER_V1 = [[
local Player = {}
Player.__index = Player
Player.SPEED = 200
Player.hp = 100
local count = 0
local STEP = 1
local enemies = {}
local config = { gravity = 10 }
local function clamp(v) return v end
function Player.new(x) return setmetatable({ x = x }, Player) end
function Player:move(dt) self.x = self.x + clamp(Player.SPEED) * dt end
function Player.inc() count = count + STEP; return count end
function Player.spawn(n) enemies[#enemies + 1] = n; return #enemies end
function Player.enemyCount() return #enemies end
function Player.gravity() return config.gravity end
function Player.setGravity(g) config.gravity = g end
function Player.version() return "v1" end
function Player.old() return "old" end
function Player.touch() Player.touched = (Player.touched or 0) + 1 end
return Player
]]
local function player(v) -- the same module with a few edits
  local s = PLAYER_V1
  if v >= 2 then
    s = s:gsub("SPEED = 200", "SPEED = 300"):gsub("STEP = 1", "STEP = 5"):gsub("gravity = 10", "gravity = 20")
         :gsub('"v1"', '"v2"'):gsub("function Player.old%(%) return \"old\" end\n", "function Player.extra() return \"extra\" end\n")
  end
  if v >= 3 then
    s = s:gsub("SPEED = 300", "SPEED = 400"):gsub("gravity = 20", "gravity = 30"):gsub('"v2"', '"v3"')
  end
  return s
end

put("main.lua", "-- game main\n")
put("conf.lua", "function love.conf(t) end\n")
put("lib/util.lua", "local U = {}\nfunction U.twice(x) return x * 2 end\nreturn U\n")
put("player.lua", player(1))

local Hot = nil
do
  package.loaded.hotagent = nil
  _G.HOTAGENT = true
  Hot = dofile("libs/hotagent.lua")
  package.loaded.hotagent = Hot
  Hot.setup{ log = function(s) LOG[#LOG + 1] = s end }
end
ok("HOTAGENT flag switches it on", Hot.active)
ok("require is wrapped", require ~= realRequire)
ok("watching the project's lua files", Hot.status().files >= 4)

-- the game's callbacks, defined AFTER the agent (as in main.lua)
local userUpdates, userDrawn = 0, 0
love.update = function(dt) userUpdates = userUpdates + 1 end
love.draw = function() userDrawn = userDrawn + 1 end
ok("love.update is the agent's wrapper", love.update ~= nil)

local function tick(n) for _ = 1, n or 4 do love.update(0.3) end end   -- the agent polls inside love.update

local Player = require("player")
local util = require("lib.util")
local inst = Player.new(0)
Player.inc(); Player.inc(); Player.inc()
Player.spawn("a"); Player.spawn("b")
Player.hp = 55                                   -- the game changed this at runtime
Player.custom = function() return "added by the game" end
clearLog(); tick()
eq("no change -> no reload", logText(), "")
eq("user update still runs", userUpdates, 4)

------------------------------------------------------------------------------------------ plain reload --
put("player.lua", player(2))
tick()
has("reload is announced", logText(), "[hot] reloaded player.lua")
ok("module table identity is kept", Player == package.loaded.player)
eq("held reference sees the new function", Player.version(), "v2")
eq("an added function appears", Player.extra and Player.extra(), "extra")
eq("a deleted function is removed", Player.old, nil)
eq("instances made before the reload use the new method + untouched constant", (function() inst:move(1); return inst.x end)(), 300)
eq("a field the game changed keeps its runtime value", Player.hp, 55)
eq("a function the game added survives", Player.custom and Player.custom(), "added by the game")
eq("module local keeps its runtime value (count 3 -> 8 with the edited STEP 5)", Player.inc(), 8)
eq("module local table keeps its entries", Player.enemyCount(), 2)
eq("an untouched local table takes the edited value", Player.gravity(), 20)
has("log says locals were kept", logText(), "kept")

-- the module's own `Player` upvalue must be the LIVE table: a write inside new code lands in package.loaded
Player.touch()
eq("new code writes into the live module table", package.loaded.player.touched, 1)

------------------------------------------------------------------------------------------ runtime edits win --
Player.SPEED = 123                               -- runtime change of a plain field
Player.setGravity(77)                            -- runtime change inside a module-local table
clearLog()
put("player.lua", player(3))
tick()
eq("a field the game changed is not overwritten by the source", Player.SPEED, 123)
eq("a local table the game changed is not overwritten", Player.gravity(), 77)
eq("function edits still apply", Player.version(), "v3")

------------------------------------------------------------------------------------------ bad saves --
clearLog()
put("player.lua", player(3):gsub("function Player.version%(%) return \"v3\" end", "function Player.version( return \"broken\" end"))
tick()
has("syntax error is reported", logText(), "could not reload player.lua")
has("the raw file:line message follows (the console jumps on it)", logText(), "player.lua:")
eq("old code keeps running after a syntax error", Player.version(), "v3")
ok("failure state is set", Hot.status().failure ~= nil)
drawn = {}; love.draw()
local sawBanner = false
for _, t in ipairs(drawn) do if t:find("could not reload player.lua", 1, true) then sawBanner = true end end
ok("the game window shows the failure", sawBanner)

clearLog()
put("player.lua", player(3):gsub('return "v3" end', 'return "v3" end\nerror("boom at top level")'))
tick()
has("a failing top level is reported", logText(), "boom at top level")
eq("old code keeps running after a top-level error", Player.version(), "v3")

clearLog()
put("player.lua", player(3):gsub('"v3"', '"fixed"'))
tick()
eq("a fixed save loads", Player.version(), "fixed")
eq("failure state is cleared", Hot.status().failure, nil)
eq("state still intact after the failed attempts", Player.enemyCount(), 2)

------------------------------------------------------------------------------------------ runtime errors --
put("lib/risky.lua", "local R = {}\nfunction R.go() return 'fine' end\nreturn R\n")
tick(); -- picks the new file up
local Risky = require("lib.risky")
love.update = function(dt) Risky.go() end
clearLog()
put("lib/risky.lua", "local R = {}\nfunction R.go() local t = nil; return t.x end\nreturn R\n")
tick(3)
ok("a runtime error pauses instead of crashing", Hot.status().paused)
has("the error is logged for the console", logText(), "error in love.update")
has("with a traceback location", logText(), "risky.lua")
local before = userUpdates
userDrawn = 0
love.draw()
eq("the game's draw is skipped while paused", userDrawn, 0)
clearLog()
put("lib/risky.lua", "local R = {}\nfunction R.go() return 'fixed' end\nreturn R\n")
tick(3)
eq("saving a fix resumes", Hot.status().paused, false)
has("resume is logged", logText(), "[hot] resumed")
love.draw()
eq("draw runs again", userDrawn, 1)

------------------------------------------------------------------------------------------ main.lua --
local MAIN_V1 = [[
local frames = 0
local SPEED = 10
function love.update(dt) frames = frames + 1; LASTFRAMES = frames; LASTSPEED = SPEED end
function love.draw() end
]]
put("main.lua", MAIN_V1)
local function runMain() local c = assert(loadfile(ROOT .. "/main.lua")); c() end
-- first definition goes through the agent's proxy, exactly like a real main.lua body
runMain()
tick(5)                                        -- main.lua itself is picked up as a change at start: skip noise
clearLog()
tick(3)
local f1 = LASTFRAMES
ok("main callbacks are running", f1 and f1 >= 3)
eq("main local at its source value", LASTSPEED, 10)
put("main.lua", (MAIN_V1:gsub("frames = frames %+ 1", "frames = frames + 100"):gsub("SPEED = 10", "SPEED = 20")))
tick(3)
has("main.lua reload is announced", logText(), "reloaded main.lua")
has("and says love.load is not re-run", logText(), "love.load is not run again")
ok("main's `frames` local was carried over, not reset", LASTFRAMES > f1 + 50)
eq("an untouched main local took the edit", LASTSPEED, 20)
clearLog()
put("main.lua", "local frames = 0\nfunction love.update(dt) this is not lua\n")
tick(3)
has("a broken main.lua is rejected", logText(), "could not reload main.lua")
local n0 = LASTFRAMES; tick(2)
ok("the previous main callbacks keep running", LASTFRAMES > n0)

------------------------------------------------------------------------------------------ timing edge cases --
-- same second, same size: stat() cannot tell, the content comparison can
put("lib/num.lua", "return { n = 200 }\n")
tick()
local Num = require("lib.num")
tick(3)                                        -- the baseline text is read while the file is recent
clearLog()
put("lib/num.lua", "return { n = 300 }\n", true)
tick(3)
eq("a same-second same-size save is still noticed", Num.n, 300)

-- a half-written file is not loaded: the signature changes between two polls, the reload waits
put("lib/slow.lua", "return { v = 1 }\n")
tick(); local Slow = require("lib.slow"); tick(3)
clearLog()
put("lib/slow.lua", "return { v = ")             -- half written (would be a syntax error)
love.update(0.3)                               -- poll sees the change, starts waiting
put("lib/slow.lua", "return { v = 2 }\n")        -- the writer finishes
tick(3)
eq("the finished file loads", Slow.v, 2)
eq("the half-written text never produced an error", logText():find("could not reload", 1, true), nil)

------------------------------------------------------------------------------------------ directives + hooks --
put("lib/once.lua", "-- hot: skip\nlocal O = { v = 1 }\nreturn O\n")
tick(); local Once = require("lib.once"); tick(3); clearLog()
put("lib/once.lua", "-- hot: skip\nlocal O = { v = 2 }\nreturn O\n")
tick(3)
eq("`-- hot: skip` is never reloaded", Once.v, 1)
has("and says why", logText(), "hot: skip")

put("lib/fresh.lua", "-- hot: fresh\nreturn { v = 1 }\n")
tick(); local Fresh = require("lib.fresh"); tick(3)
put("lib/fresh.lua", "-- hot: fresh\nreturn { v = 2 }\n")
tick(3)
eq("`-- hot: fresh` replaces the module", package.loaded["lib.fresh"].v, 2)
ok("without merging into the old table", package.loaded["lib.fresh"] ~= Fresh)

put("lib/hooked.lua", "local H = { calls = 0 }\nfunction H.on_hot_reload(self) self.calls = self.calls + 1 end\nreturn H\n")
tick(); local Hooked = require("lib.hooked"); tick(3)
local seen
Hot.onReload = function(name, path) seen = name .. "|" .. path end
put("lib/hooked.lua", "local H = { calls = 0 }\nfunction H.on_hot_reload(self) self.calls = self.calls + 1 end\nfunction H.extra() end\nreturn H\n")
tick(3)
eq("module on_hot_reload hook runs after its reload", Hooked.calls, 1)
eq("hot.onReload runs", seen, "lib.hooked|lib/hooked.lua")

put("lib/ctor.lua", "return function(x) return x + 1 end\n")
tick(); local ctor = require("lib.ctor"); tick(3); clearLog()
put("lib/ctor.lua", "return function(x) return x + 100 end\n")
tick(3)
eq("a module returning a function is replaced", package.loaded["lib.ctor"](1), 101)
eq("holders of the old function keep it", ctor(1), 2)
has("and the log says so", logText(), "not a table")

-- files that are not loaded modules, and extra extensions
Hot.setup{ exts = { "lua", "glsl" } }
local changed = {}
Hot.onChange = function(p) changed[#changed + 1] = p end
put("shader.glsl", "void a() {}\n")
put("scene_data.lua", "return {}\n")
tick(); tick(); -- scan (every 2s of agent time) picks the new files up
for _ = 1, 8 do love.update(0.3) end
changed = {}
put("shader.glsl", "void b() {}\n")
put("scene_data.lua", "return { x = 1 }\n")
tick(3)
table.sort(changed)
eq("non-module changes reach onChange", table.concat(changed, ","), "scene_data.lua,shader.glsl")

clearLog()
put("conf.lua", "function love.conf(t) t.window = nil end\n")
tick(3)
has("conf.lua says a restart is needed", logText(), "restart")

------------------------------------------------------------------------------------------ shared state --
-- a function ADDED by an edit must use the same module-local cell as the old functions (one local, one cell)
put("lib/shared.lua", "local S = {}\nlocal count = 0\nlocal function bump() count = count + 1 end\nfunction S.a() bump(); return count end\nfunction S.get() return count end\nreturn S\n")
tick(); local Shared = require("lib.shared"); tick(3)
Shared.a(); Shared.a(); Shared.a()
put("lib/shared.lua", "local S = {}\nlocal count = 0\nlocal function bump() count = count + 1 end\nfunction S.a() bump(); return count end\nfunction S.get() return count end\nfunction S.b() count = count + 10; return count end\nreturn S\n")
tick(3)
eq("an added function sees the kept local", Shared.b(), 13)
eq("and the old functions see what the added one wrote", Shared.get(), 13)
eq("and the other way round", (function() Shared.a(); return Shared.b() end)(), 24)

-- a local helper shared by several functions keeps ITS locals even when the edit adds an earlier caller of it
put("lib/helper.lua", "local M = {}\nlocal total = 0\nlocal function tally(n) total = total + n; return total end\nfunction M.b() return tally(1) end\nfunction M.c() return tally(2) end\nreturn M\n")
tick(); local Helper = require("lib.helper"); tick(3)
Helper.b(); Helper.b(); Helper.b()
put("lib/helper.lua", "local M = {}\nlocal total = 0\nlocal function tally(n) total = total + n; return total end\nfunction M.a() return tally(100) end\nfunction M.b() return tally(1) end\nfunction M.c() return tally(2) end\nreturn M\n")
tick(3)
eq("a shared helper keeps its state when callers are added", Helper.b(), 4)
eq("and the new caller shares it", Helper.a(), 104)

------------------------------------------------------------------------------------------ saves that delete + recreate --
-- some editors save by deleting and recreating the file: a poll in between must not lose the baseline
put("lib/atomic.lua", "return { v = 1 }\n")
tick(); local Atomic = require("lib.atomic"); tick(3)
FILES["lib/atomic.lua"] = nil                  -- gone for a moment
tick(4)                                        -- polls AND a directory scan happen while it is missing
put("lib/atomic.lua", "return { v = 2 }\n")   -- recreated with new content
tick(3)
eq("a delete + recreate save is still noticed", Atomic.v, 2)

------------------------------------------------------------------------------------------ forced reload --
put("lib/forced.lua", "return { v = 1 }\n")
tick(); local Forced = require("lib.forced"); tick(3)
put("lib/forced.lua", "return { v = 2 }\n")
eq("hot.reload returns true", Hot.reload("lib/forced.lua"), true)
eq("hot.reload applies the file now", Forced.v, 2)
clearLog(); tick(4)
eq("the poll does not reload it a second time", logText():find("reloaded lib/forced.lua", 1, true), nil)

------------------------------------------------------------------------------------------ unsupported Lua --
do
  local savedJoin, savedPrint, printed = debug.upvaluejoin, print, {}
  debug.upvaluejoin = nil
  print = function(t) printed[#printed + 1] = tostring(t) end
  local Lame = dofile("libs/hotagent.lua")
  debug.upvaluejoin, print = savedJoin, savedPrint
  eq("a Lua without debug.upvaluejoin: stays off", Lame.active, false)
  has("and says why", table.concat(printed, "\n"), "debug.upvaluejoin")
end

------------------------------------------------------------------------------------------ callbacks stay transparent --
local got
love.keypressed = function(k, sc, rep) got = k .. "|" .. tostring(sc) .. "|" .. tostring(rep) end
love.keypressed("a", "a", false)
eq("other callbacks are passed through with all arguments", got, "a|a|false")
love.keypressed = nil
eq("a callback set to nil disappears again", love.keypressed, nil)
ok("love.draw / update always exist so the overlay and polling run", love.draw ~= nil and love.update ~= nil)

print(("test_hotagent: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
