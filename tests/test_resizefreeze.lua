-- tests/test_resizefreeze.lua : freeze on a snapshot while resizing (suite/resizefreeze.lua).
-- Run from the project root:   luajit tests/test_resizefreeze.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function ok(name, cond) if cond then passed = passed + 1 else failed = failed + 1; print("FAIL  " .. name) end end

local now, W, H = 0, 800, 600
local drawn, resized, updated, frozenTicks, blits, canvasesMade = 0, {}, 0, 0, {}, 0
local current, button, pendingDt = nil, false, 0.016
local function newCanvas(w, h)
  canvasesMade = canvasesMade + 1
  return { getWidth = function() return w end, getHeight = function() return h end, setFilter = function() end }
end
love = {
  timer = { getTime = function() return now end, step = function() return pendingDt end },
  graphics = {
    newCanvas = newCanvas, getDimensions = function() return W, H end, getCanvas = function() return current end,
    setCanvas = function(c) current = type(c) == "table" and c[1] or c end,
    clear = function() end, setColor = function() end,
    draw = function(c, x, y, r, sx, sy) blits[#blits + 1] = { sx = sx, onScreen = current == nil } end,
  },
  draw = function() drawn = drawn + 1 end,
  update = function() updated = updated + 1 end,
  resize = function(w, h) resized[#resized + 1] = { w, h } end,
}
local F = require("suite.resizefreeze")
F.inject{ buttons = function() return button end, driver = "x11", realTime = function() return now end }
F.install{ frozenUpdate = function() frozenTicks = frozenTicks + 1 end }
local function frame(dt) now = now + dt; pendingDt = dt; local d = love.timer.step(); love.update(d); love.draw() end

love.resize(800, 600); ok("start-up resize forwarded", #resized == 1)
frame(0.016); ok("app drawn into snapshot", drawn == 1 and #blits == 1 and blits[1].onScreen)

-- real popup helper from ultimate_ui: must not restart its pop-in across a freeze
package.loaded["ultimate_ui.ui.helpers"] = nil
local okH, helpers = pcall(require, "ultimate_ui.ui.helpers")
local t0
if okH and helpers.getPopupTime then helpers.getPopupTime("m"); frame(0.016); t0 = helpers.getPopupTime("m") end

-- drag with the cursor OUTSIDE the window, button held, long stalls included
button = true
local d0, u0 = drawn, updated
for i = 1, 40 do
  W, H = 800 + i * 5, 600 + i * 3
  love.resize(W, H); frame(i % 7 == 0 and 0.4 or 0.016)      -- some frames stall 400 ms
end
ok("tools not drawn while dragging", drawn == d0)
ok("tools not updated while dragging", updated == u0 and frozenTicks > 0)
ok("resize not forwarded while dragging", #resized == 1)
ok("stretched snapshot shown", blits[#blits].sx > 1 and blits[#blits].onScreen)
ok("no canvas per resize event", canvasesMade == 1)
ok("stalls do NOT thaw while button is held", F.isFrozen())

-- release: ONE resize at the final size, no timer involved (0 ms later)
button = false; frame(0.016)
ok("one resize on release", #resized == 2 and resized[2][1] == W and resized[2][2] == H)
ok("thawed", not F.isFrozen())
frame(0.016); ok("snapshot rebuilt at new size", canvasesMade == 2 and drawn == d0 + 2)
ok("no repeat resize", #resized == 2)
ok("first update after thaw gets a clamped dt", updated >= 2)

if t0 then
  local t1 = helpers.getPopupTime("m")
  ok("pop-in NOT restarted by resize (clock continuous)", t1 >= t0 and t1 < 0.5)
else print("note: ultimate_ui helpers not loadable headless; popup check skipped") end

-- shell clock: a frozen drag and a stalled frame are not time jumps
local a = love.timer.getTime(); frame(5.0); ok("5 s stall shows as <= MAX_STEP", love.timer.getTime() - a <= F.MAX_STEP + 1e-9)
ok("real time still real", love.timer.getRealTime() > love.timer.getTime())

-- fail-safe: a stuck button cannot freeze the window forever
button = true; love.resize(900, 700); frame(0.016)
ok("frozen again", F.isFrozen())
now = now + F.FAILSAFE + 0.1; frame(0.016)
ok("fail-safe thaws a stuck button", not F.isFrozen())

-- unknown driver (Wayland): falls back to quiet period, still no early thaw while events keep coming
F.inject{ buttons = function() return true end, driver = "wayland", realTime = function() return now end }
love.resize(950, 720); frame(0.016); ok("frozen (wayland)", F.isFrozen())
now = now + 0.1; love.resize(960, 725); frame(0.016); ok("events keep it frozen (wayland)", F.isFrozen())
now = now + F.QUIET + 0.01; frame(0.016); ok("quiet period ends it (wayland)", not F.isFrozen())

print(("resize freeze: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
