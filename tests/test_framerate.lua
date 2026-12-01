-- tests/test_framerate.lua : VSync + Frame Limit (suite/framerate.lua) against a mock love + simulated clock.
--   texlua tests/test_framerate.lua      (from the Monolith folder)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

-- mock window: records every VSync change in order, so ordering can be checked
local win = { vsync = 1, calls = {}, hasSetVSync = true }
love = {
  window = {
    setVSync = function(v) win.calls[#win.calls + 1] = "set:" .. v; if win.refuse then return end win.vsync = v end,
    getVSync = function() return win.vsync end,
    getMode = function() return 1280, 720, { fullscreen = false, vsync = win.vsync } end,
    updateMode = function(w, h, flags) win.calls[#win.calls + 1] = "mode:" .. tostring(flags.vsync); win.vsync = flags.vsync; return true end,
  },
  timer = { getTime = function() return 0 end, sleep = function() end },
}

local F = require("suite.framerate")

----------------------------------------------------------------------- the list --
eq("limits are exactly 60,144,240,360,500", table.concat(F.LIMITS, ","), "60,144,240,360,500")
for _, bad in ipairs({ 0, -1, 1, 59, 61, 143, 144.5, 501, 1000, 5000, 1e9, math.huge, -math.huge, 0 / 0 }) do
  ok("not allowed: " .. tostring(bad), not F.isAllowed(bad))
  ok("normalizes to default: " .. tostring(bad), F.normalizeLimit(bad) == F.DEFAULT_LIMIT)
end
for _, bad in ipairs({ "unlimited", "Unlimited", "none", "off", "", "0", "9999", "inf", "nan", "60fps", {}, true }) do
  eq("normalize garbage " .. tostring(bad), F.normalizeLimit(bad), F.DEFAULT_LIMIT)
end
eq("nil normalizes to default", F.normalizeLimit(nil), F.DEFAULT_LIMIT)
for _, v in ipairs(F.LIMITS) do
  eq("allowed " .. v, F.isAllowed(v), true)
  eq("string '" .. v .. "' accepted", F.normalizeLimit(tostring(v)), v)
  eq("spaced string accepted", F.normalizeLimit(" " .. v .. " "), v)
end
ok("no unlimited entry in the list", (function() for _, v in ipairs(F.LIMITS) do if type(v) ~= "number" or v <= 0 or v == math.huge then return false end end return true end)())

------------------------------------------------------------------ defaults + rules --
eq("starts with VSync on", F.vsyncOn(), true)
eq("limit defaults to 60", F.limit(), 60)
eq("limit not selectable while VSync is on", F.limitSelectable(), false)
local good, why = F.setLimit(144)
eq("setLimit refused while VSync is on", good, false)
ok("refusal says why", why and why:find("VSync"))
eq("limit unchanged by the refused call", F.limit(), 60)

local events = {}
F.onChange(function(what, v, l) events[#events + 1] = what .. ":" .. tostring(v) .. ":" .. l end)

win.calls = {}
eq("VSync off works", F.setVSync(false), true)
eq("VSync now off", F.vsyncOn(), false)
eq("window got set:0", win.calls[1], "set:0")
eq("limit now selectable", F.limitSelectable(), true)
eq("limiter active with VSync off", F.limiterActive(), true)
eq("listener told about vsync", events[1], "vsync:false:60")

for _, v in ipairs(F.LIMITS) do eq("select " .. v, F.setLimit(v), true); eq("limit is " .. v, F.limit(), v) end
for _, bad in ipairs({ 0, 1000, 5000, math.huge, -1, 0 / 0, "unlimited", "0", nil, 144.5, {} }) do
  local r = F.setLimit(bad)
  eq("setLimit refuses " .. tostring(bad), r, false)
  eq("limit still 500 after " .. tostring(bad), F.limit(), 500)
end
eq("string limit accepted when allowed", F.setLimit("240"), true)
eq("limit 240", F.limit(), 240)

eq("VSync back on", F.setVSync(true), true)
eq("window got set:1", win.calls[#win.calls], "set:1")
eq("limit not selectable again", F.limitSelectable(), false)
eq("saved limit survives VSync on", F.limit(), 240)
eq("limiter inactive with VSync on", F.limiterActive(), false)
eq("setLimit refused again", F.setLimit(60), false)

------------------------------------------- a driver that ignores VSync cannot go uncapped --
win.vsync = 0                                  -- driver says "off" although the setting says On
F.setVSync(true)
win.vsync = 0
F.vsyncEffective(true)                         -- (the driver is re-checked about once a second in real use)
eq("setting is On", F.vsyncOn(), true)
eq("driver reports off: limiter takes over", F.limiterActive(), true)
win.vsync = 1
F.vsyncEffective(true)
eq("driver reports on: limiter idle", F.limiterActive(), false)
win.vsync = -1                                 -- adaptive counts as on
F.vsyncEffective(true)
eq("adaptive vsync counts as on", F.limiterActive(), false)
win.vsync = 1

--------------------------------------------------------------------- restore / file --
F.restore("off", 360)
eq("restore off", F.vsyncOn(), false); eq("restore 360", F.limit(), 360)
F.restore("on", "144")
eq("restore on", F.vsyncOn(), true); eq("restore keeps saved limit", F.limit(), 144)
F.restore("off", "unlimited")
eq("restore garbage limit -> 60 (VSync off, still capped)", F.limit(), 60)
eq("restore garbage keeps VSync off", F.vsyncOn(), false)
F.restore("off", 0)
eq("restore 0 -> 60", F.limit(), 60)
F.restore("off", nil)
eq("restore nil -> 60", F.limit(), 60)
F.restore(nil, 240)
eq("restore nil vsync -> On", F.vsyncOn(), true)
F.restore("OFF", 500)
eq("restore OFF is case-insensitive", F.vsyncOn(), false)
local lines = F.optionLines()
eq("option line vsync", lines[1], "vsync=off")
eq("option line framelimit", lines[2], "framelimit=500")
F.restore("on", 144)

-- ordering: when restoring "off", the limit is already valid when the window stops syncing
local seenLimit
love.window.setVSync = function(v) if v == 0 then seenLimit = F.limit() end win.vsync = v end
F.restore("off", 360)
eq("limit already 360 when VSync went off", seenLimit, 360)
love.window.setVSync = function(v) win.calls[#win.calls + 1] = "set:" .. v; if win.refuse then return end win.vsync = v end

-- fallback to updateMode when love.window.setVSync does not exist
local saved = love.window.setVSync
love.window.setVSync = nil
win.calls = {}
F.restore("on", 144)
F.setVSync(false)
eq("fallback uses updateMode", win.calls[#win.calls], "mode:0")
love.window.setVSync = saved
F.restore("on", 60)

-- a window that refuses the change reports failure
win.refuse = true
F.restore("on", 60)
local r = F.setVSync(false)
eq("refused window change reports failure", r, false)
win.refuse = nil
F.restore("on", 60)

--------------------------------------------------------------------- the pacer --
-- Simulated clock. Reading the clock costs 2us; sleep() overshoots by up to 1.2ms like a real OS.
local function simulate(fps, frames, workFn, seed)
  math.randomseed(seed or 7)
  local t = 0
  local clock = function() t = t + 2e-6; return t end
  local sleep = function(s) t = t + s + math.random() * 0.0012 end
  local pacer = F.newPacer(clock, sleep)
  local stamps = {}
  for i = 1, frames do
    t = t + workFn(i)                 -- the frame's own update + draw work
    pacer.pace(fps)
    stamps[#stamps + 1] = t           -- the moment this frame is allowed to go on
  end
  return stamps
end

for _, fps in ipairs(F.LIMITS) do
  local frame = 1 / fps
  -- light, jittery work: far below the budget
  local s = simulate(fps, 3000, function() return math.random() * frame * 0.4 end)
  local minGap, maxGap = math.huge, 0
  for i = 2, #s do minGap = math.min(minGap, s[i] - s[i - 1]); maxGap = math.max(maxGap, s[i] - s[i - 1]) end
  ok(("%d fps: no frame completes faster than the limit (min gap %.3fms vs %.3fms)"):format(fps, minGap * 1000, frame * 1000), minGap >= frame - 1e-9)
  local avg = (#s - 1) / (s[#s] - s[1])
  ok(("%d fps: average rate never above the limit (%.1f)"):format(fps, avg), avg <= fps + 1e-6)
  ok(("%d fps: and close to it (%.1f)"):format(fps, avg), avg >= fps * 0.9)

  -- a stall (one frame takes 10 frames' time) must NOT be followed by a catch-up burst
  local stall = simulate(fps, 400, function(i) if i == 100 then return frame * 10 end return frame * 0.1 end)
  local worst = math.huge
  for i = 102, #stall do worst = math.min(worst, stall[i] - stall[i - 1]) end
  ok(("%d fps: no catch-up burst after a stall"):format(fps), worst >= frame - 1e-9)

  -- heavy work (over budget): the pacer adds nothing and never blocks
  local heavy = simulate(fps, 200, function() return frame * 1.5 end)
  local gapH = (heavy[#heavy] - heavy[1]) / (#heavy - 1)
  ok(("%d fps: over-budget frames are not slowed further (%.3fms)"):format(fps, gapH * 1000), gapH <= frame * 1.5 + 1e-4)
end

-- zero-work frames (an empty app) are the worst case for runaway rates
for _, fps in ipairs(F.LIMITS) do
  local s = simulate(fps, 2000, function() return 0 end)
  local avg = (#s - 1) / (s[#s] - s[1])
  ok(("%d fps: empty frames are capped (%.1f fps)"):format(fps, avg), avg <= fps + 1e-6)
end

-- reset forgets the schedule
do
  local t = 0
  local pacer = F.newPacer(function() t = t + 1e-6; return t end, function(s) t = t + s end)
  pacer.pace(60); pacer.reset()
  local waited = pacer.pace(60)
  eq("first frame after reset does not wait", waited, 0)
end

-------------------------------------------------------- the loop wiring (love.run) --
-- FrameRate.run must call the pacer after every frame, drawing or not.
do
  local calls = { sleep = 0, present = 0, draw = 0 }
  local t = 0
  F.inject({ clock = function() t = t + 1e-6; return t end, sleep = function(s) calls.sleep = calls.sleep + 1; t = t + s end })
  love.arg = { parseGameArguments = function() return {} end }
  love.event = { pump = function() end, poll = function() return function() return nil end end }
  love.handlers = {}
  local active = true
  love.graphics = { isActive = function() return active end, origin = function() end, clear = function() end,
    getBackgroundColor = function() return 0, 0, 0 end, present = function() calls.present = calls.present + 1 end }
  love.timer.step = function() return 0.016 end
  love.draw = function() calls.draw = calls.draw + 1 end
  love.update = function() end
  F.restore("off", 144)
  local step = F.run()
  for _ = 1, 10 do step() end
  eq("ten frames presented", calls.present, 10)
  active = false
  for _ = 1, 10 do step() end
  eq("an inactive window is still paced (no busy loop)", calls.present, 10)
  ok("sleep was used while limiting", calls.sleep > 0)

  -- quitting returns exactly what stock LÖVE returns: the exit code AND the restart argument
  local fired = false
  love.event.poll = function() return function() if fired then return nil end; fired = true; return "quit", 0, "restart" end end
  love.quit = nil
  local r1, r2 = F.run()()
  eq("love.run returns the exit code on quit", r1, 0)
  eq("love.run returns the restart argument on quit", r2, "restart")
  fired = false
  love.event.poll = function() return function() if fired then return nil end; fired = true; return "quit" end end
  local q1, q2 = F.run()()
  eq("a plain quit still exits with 0", q1, 0)
  eq("... and no restart argument", q2, nil)
  F.inject(nil)
end

print(("framerate: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
