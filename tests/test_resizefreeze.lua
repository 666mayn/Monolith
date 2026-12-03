-- tests/test_resizefreeze.lua : the window freezes on a snapshot while it is resized (suite/resizefreeze.lua).
-- Run from the project root:   texlua tests/test_resizefreeze.lua     (or luajit / lua)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function ok(name, cond) if cond then passed = passed + 1 else failed = failed + 1; print("FAIL  " .. name) end end

local mouseIn = true
local now, W, H = 0, 800, 600
local drawn, resized, updated, blits, canvasesMade = 0, {}, 0, {}, 0
local current
local function newCanvas(w, h)
  canvasesMade = canvasesMade + 1
  return { getWidth = function() return w end, getHeight = function() return h end, setFilter = function() end, w = w, h = h }
end
love = {
  timer = { getTime = function() return now end },
  graphics = {
    newCanvas = newCanvas, getDimensions = function() return W, H end, getCanvas = function() return current end,
    setCanvas = function(c) current = type(c) == "table" and c[1] or c end,
    clear = function() end, setColor = function() end,
    draw = function(c, x, y, r, sx, sy) blits[#blits + 1] = { c = c, sx = sx, sy = sy, onScreen = current == nil } end,
  },
  draw = function() drawn = drawn + 1 end,
  update = function() updated = updated + 1 end,
  window = { hasMouseFocus = function() return mouseIn end },
  resize = function(w, h) resized[#resized + 1] = { w, h } end,
}
local F = require("suite.resizefreeze")
F.install()

-- start-up sizing (no snapshot yet) is forwarded untouched
love.resize(800, 600)
ok("start-up resize forwarded", #resized == 1)

-- a normal frame draws the app into the snapshot, then blits it to the screen
love.draw()
ok("app drawn", drawn == 1)
ok("snapshot blitted to screen", #blits == 1 and blits[1].onScreen)

-- user drags the window edge: many resize events, many frames
for i = 1, 30 do
  now = now + 0.016; W, H = 800 + i * 5, 600 + i * 3
  love.resize(W, H); love.update(0.016); love.draw()
end
ok("app not drawn while resizing", drawn == 1)
ok("resize not forwarded while dragging", #resized == 1)
ok("window shows the stretched snapshot", #blits == 31 and blits[31].sx > 1 and blits[31].onScreen)
ok("no new canvas per resize frame", canvasesMade == 1)
ok("update keeps running", updated == 30)

-- edge held still with the pointer on the border (outside the window): events stop but the drag has not
mouseIn = false
now = now + F.SETTLE + 0.3
love.update(0.016); love.draw()
ok("held still outside the window: still frozen", #resized == 1 and drawn == 1)
now = now + 0.5
love.update(0.016)
ok("still frozen before HOLD runs out", #resized == 1)
-- drag moves again, then is released with the pointer back over the window
now = now + 0.1; W, H = W + 10, H + 10; love.resize(W, H); love.update(0.016)
mouseIn = true
-- drag stops: after SETTLE the app gets ONE resize with the final size, then draws again at that size
now = now + F.SETTLE + 0.01
love.update(0.016)
ok("one resize forwarded after settling", #resized == 2 and resized[2][1] == W and resized[2][2] == H)
love.draw()
ok("app draws again", drawn == 2)
ok("snapshot rebuilt at the new size", canvasesMade == 2 and (blits[#blits].sx or 1) == 1)
love.update(0.016)
ok("no repeat resize", #resized == 2)

-- pointer stuck outside (released outside the window): the HOLD cap ends the freeze
mouseIn = false
now = now + 0.1; W, H = W + 10, H + 10; love.resize(W, H); love.update(0.016); love.draw()
now = now + F.HOLD - 0.1; love.update(0.016)
ok("frozen until HOLD", #resized == 2)
now = now + 0.2; love.update(0.016)
ok("released by the HOLD cap", #resized == 3 and resized[3][1] == W)

print(("resize freeze: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
