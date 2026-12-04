local FrameRate = {}

FrameRate.LIMITS = { 60, 144, 240, 360, 500 }
FrameRate.DEFAULT_LIMIT = 60
FrameRate.SPIN = 0.0015           -- seconds spun (not slept) at the end of each frame
FrameRate.IDLE_SLEEP = 0.001      -- what the stock love.run sleeps per frame when nothing else paces it

local state = { vsync = true, limit = FrameRate.DEFAULT_LIMIT }
local listeners = {}
local host = {}                   -- injected for tests: clock, sleep (default: love.timer)

local function clock()
  if host.clock then return host.clock() end
  if love and love.timer and love.timer.getRealTime then return love.timer.getRealTime() end
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function sleep(s)
  if host.sleep then return host.sleep(s) end
  if love and love.timer and love.timer.sleep then return love.timer.sleep(s) end
end

function FrameRate.inject(h) host = h or {} end

function FrameRate.isAllowed(n)
  if type(n) ~= "number" then return false end
  for _, v in ipairs(FrameRate.LIMITS) do if v == n then return true end end
  return false
end

function FrameRate.normalizeLimit(v)
  if type(v) == "string" then v = tonumber((v:gsub("%s+", ""))) end
  if FrameRate.isAllowed(v) then return v end
  return FrameRate.DEFAULT_LIMIT
end

function FrameRate.vsyncOn() return state.vsync end
function FrameRate.limit() return state.limit end

function FrameRate.limitSelectable() return not state.vsync end

function FrameRate.onChange(fn) listeners[#listeners + 1] = fn end

local function notify(what)
  for _, fn in ipairs(listeners) do pcall(fn, what, state.vsync, state.limit) end
end

local function driverVSync()
  local w = love and love.window
  if not (w and w.getVSync) then return nil end
  local ok, v = pcall(w.getVSync)
  if ok and type(v) == "number" then return v end
  return nil
end

local function applyToWindow(on)
  local w = love and love.window
  if not w then return false end
  local mode = on and 1 or 0
  if w.setVSync then
    local ok = pcall(w.setVSync, mode)
    if ok then return true end
  end
  if w.getMode and w.updateMode then
    local ok, ww, hh, flags = pcall(w.getMode)
    if ok and ww then
      flags = flags or {}
      flags.vsync = mode
      return (pcall(w.updateMode, ww, hh, flags))
    end
  end
  return false
end

local checkedAt, effective = -1, true
function FrameRate.vsyncEffective(force)
  if not state.vsync then return false end
  local now = clock()
  if force or now - checkedAt > 1 or now < checkedAt then
    checkedAt = now
    local v = driverVSync()
    effective = (v == nil) or v ~= 0
  end
  return effective
end

function FrameRate.limiterActive() return not FrameRate.vsyncEffective() end

local function verified(on)
  local called = applyToWindow(on)
  FrameRate.vsyncEffective(true)
  local v = driverVSync()
  if v ~= nil then return (v ~= 0) == on end
  return called
end

function FrameRate.setVSync(on, quiet)
  on = not not on
  if state.vsync == on then
    local same = verified(on)
    return same, (not same) and "the window did not take the VSync change" or nil
  end
  state.vsync = on
  checkedAt = -1
  local ok = verified(on)
  if not quiet then notify("vsync") end
  return ok, (not ok) and "the window did not take the VSync change" or nil
end

function FrameRate.setLimit(n, quiet)
  if state.vsync then return false, "turn VSync off to change the Frame Limit" end
  if type(n) == "string" then n = tonumber((n:gsub("%s+", ""))) end
  if not FrameRate.isAllowed(n) then
    return false, "Frame Limit must be one of " .. table.concat(FrameRate.LIMITS, ", ")
  end
  if state.limit ~= n then
    state.limit = n
    if not quiet then notify("limit") end
  end
  return true
end

function FrameRate.restore(vsync, limit, quiet)
  state.limit = FrameRate.normalizeLimit(limit)
  local on = true
  if vsync ~= nil then
    if type(vsync) == "string" then on = (vsync:lower() ~= "off" and vsync ~= "0" and vsync:lower() ~= "false")
    else on = not not vsync end
  end
  state.vsync = not on                      -- force setVSync to see a change and re-assert the window
  FrameRate.setVSync(on, true)
  if not quiet then notify("restore") end
end

function FrameRate.optionLines()
  return { "vsync=" .. (state.vsync and "on" or "off"), "framelimit=" .. state.limit }
end

function FrameRate.newPacer(clockFn, sleepFn, spin)
  spin = spin or FrameRate.SPIN
  local last                     -- when the previous frame's wait ended
  local pacer = {}
  function pacer.pace(fps)
    local frame = 1 / fps
    local now = clockFn()
    if last == nil then last = now; return 0 end
    local started = now
    local target = last + frame
    if target - now > spin then
      sleepFn(target - now - spin)
      now = clockFn()
    end
    while now < target do now = clockFn() end
    last = now
    return now - started
  end
  function pacer.reset() last = nil end
  return pacer
end

local pacer
local function framePace()
  if not pacer then pacer = FrameRate.newPacer(clock, sleep) end
  if FrameRate.limiterActive() then
    pacer.pace(state.limit)
  else
    pacer.reset()
    sleep(FrameRate.IDLE_SLEEP)             -- the stock loop's own yield
  end
end
FrameRate.pace = framePace

function FrameRate.run()
  if love.load then love.load(love.arg.parseGameArguments(arg), arg) end
  if love.timer then love.timer.step() end
  local dt = 0
  return function()
    if love.event then
      love.event.pump()
      for name, a, b, c, d, e, f in love.event.poll() do
        if name == "quit" then
          if not love.quit or not love.quit() then return a or 0, b end
        end
        love.handlers[name](a, b, c, d, e, f)
      end
    end
    if love.timer then dt = love.timer.step() end
    if love.update then love.update(dt) end
    if love.graphics and love.graphics.isActive() then
      love.graphics.origin()
      love.graphics.clear(love.graphics.getBackgroundColor())
      if love.draw then love.draw() end
      love.graphics.present()
    end
    framePace()
  end
end

return FrameRate
