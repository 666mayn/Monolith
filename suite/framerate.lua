-- suite/framerate.lua
-- VSync and the Frame Limit (Code tool: Options > VSync, Options > Frame Limit).
--
--   VSync  On  : the display paces the window; the Frame Limit is not used (and cannot be changed).
--          Off : Monolith paces the window itself, to the Frame Limit.
--   Frame Limit: 60, 144, 240, 360 or 500 fps.  There is deliberately NO "unlimited" choice: with VSync
--          off and no cap, LÖVE can spin at thousands of frames per second.
--
-- How the cap is guaranteed
--   * love.run is replaced (main.lua: `love.run = FrameRate.run`) so the pacer runs after EVERY present,
--     including when the window is minimised or not drawing.
--   * Whatever reaches this module is sanitised: a saved/typed/synced limit that is not in LIMITS becomes
--     DEFAULT_LIMIT. "unlimited", 0, negative, NaN, inf and 9999 can never become the active limit.
--   * VSync is only reported "on" when the driver really has it on (love.window.getVSync). If the setting
--     says On but the driver refused (it reports 0), the pacer falls back to the Frame Limit, so a failed
--     VSync request cannot turn into an uncapped loop either.
--   * Turning VSync off arms the pacer BEFORE the window is told to stop syncing: there is no uncapped frame.
--
-- The pacer never "catches up": a slow frame is not followed by a burst of short ones, so the frame rate
-- cannot exceed the limit (it can only dip below it). Long waits are slept, the last SPIN seconds are spun
-- for accuracy (the price of the high limits: a 500 fps cap uses noticeably more CPU than a 60 fps one).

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
  -- REAL time: the shell clock (resizefreeze.lua) stands still while a resize drag is frozen
  if love and love.timer and love.timer.getRealTime then return love.timer.getRealTime() end
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function sleep(s)
  if host.sleep then return host.sleep(s) end
  if love and love.timer and love.timer.sleep then return love.timer.sleep(s) end
end

-- Test hook: FrameRate.inject{ clock = fn, sleep = fn }. Pass nothing to go back to love.timer.
function FrameRate.inject(h) host = h or {} end

------------------------------------------------------------------ the limit list --

-- Is `n` one of the allowed limits? (numbers only; the strings "144" etc. are handled by normalizeLimit)
function FrameRate.isAllowed(n)
  if type(n) ~= "number" then return false end
  for _, v in ipairs(FrameRate.LIMITS) do if v == n then return true end end
  return false
end

-- Anything -> an allowed limit. Garbage becomes the default. Never returns nil, 0 or a number off the list.
function FrameRate.normalizeLimit(v)
  if type(v) == "string" then v = tonumber((v:gsub("%s+", ""))) end
  if FrameRate.isAllowed(v) then return v end
  return FrameRate.DEFAULT_LIMIT
end

------------------------------------------------------------------------ state --

function FrameRate.vsyncOn() return state.vsync end
function FrameRate.limit() return state.limit end

-- Can the Frame Limit be changed right now? Only while VSync is off.
function FrameRate.limitSelectable() return not state.vsync end

function FrameRate.onChange(fn) listeners[#listeners + 1] = fn end

local function notify(what)
  for _, fn in ipairs(listeners) do pcall(fn, what, state.vsync, state.limit) end
end

-- the swap interval the driver reports: 0 = off, 1 = on, -1 = adaptive; nil when the query is missing
local function driverVSync()
  local w = love and love.window
  if not (w and w.getVSync) then return nil end
  local ok, v = pcall(w.getVSync)
  if ok and type(v) == "number" then return v end
  return nil
end

-- tell the window. Prefers love.window.setVSync, falls back to updateMode with the current mode.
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

-- Is the display really pacing the window right now?
-- (The setting says On AND the driver did not report 0.)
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

-- Is the pacer holding frames back to FrameRate.limit() right now?
function FrameRate.limiterActive() return not FrameRate.vsyncEffective() end

-- Apply `on` to the window and check what the driver says afterwards (when it can be asked).
-- Returns true when the window now behaves as requested. Either way the pacer follows the driver
-- (see vsyncEffective), so a refused change can never leave the loop uncapped.
local function verified(on)
  local called = applyToWindow(on)
  FrameRate.vsyncEffective(true)
  local v = driverVSync()
  if v ~= nil then return (v ~= 0) == on end
  return called
end

-- Options > VSync. Returns true, or false + reason. `quiet`: do not notify listeners (used by sync).
function FrameRate.setVSync(on, quiet)
  on = not not on
  if state.vsync == on then
    -- same setting: still re-assert it on the window (a freshly created window may differ)
    local same = verified(on)
    return same, (not same) and "the window did not take the VSync change" or nil
  end
  -- Arm the pacer first (the limit is always valid), then change the window.
  state.vsync = on
  checkedAt = -1
  local ok = verified(on)
  if not quiet then notify("vsync") end
  return ok, (not ok) and "the window did not take the VSync change" or nil
end

-- Options > Frame Limit. Refused while VSync is on, and for anything not in LIMITS.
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

-- Load both settings at once (options file, sync from another window). The limit is stored even while
-- VSync is on, so switching VSync off later resumes the saved limit. Order matters: limit first, then VSync.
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

---------------------------------------------------------------- options file --

-- lines to append to monolith_code_options.txt
function FrameRate.optionLines()
  return { "vsync=" .. (state.vsync and "on" or "off"), "framelimit=" .. state.limit }
end

-------------------------------------------------------------------- the pacer --

-- Build a pacer. pace(fps) is called once per frame, right after present: it waits until at least
-- 1/fps seconds after the previous frame, and never shortens a later frame to make up for a slow one.
-- reset() forgets the schedule (call it whenever the limiter was not in use).
function FrameRate.newPacer(clockFn, sleepFn, spin)
  spin = spin or FrameRate.SPIN
  local last                     -- when the previous frame's wait ended
  local pacer = {}
  -- Returns the seconds spent waiting.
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
    -- The next frame is measured from NOW, not from `target`: a slow frame is never followed by a
    -- run of short ones that would make up the lost time.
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

-- A drop-in love.run (LÖVE 11.x main loop) that calls the pacer after every frame.
--   main.lua:  love.run = FrameRate.run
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
