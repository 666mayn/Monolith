local Freeze = {}

Freeze.QUIET    = 0.25   -- fallback only (Wayland): seconds without a resize event before the drag counts as over
Freeze.SETTLE   = Freeze.QUIET
Freeze.FAILSAFE = 2.0    -- never stay frozen this long without a resize event, whatever the button says
Freeze.MAX_STEP = 0.05   -- the longest frame the shell clock shows to tools
Freeze.TRUSTED  = { windows = true, x11 = true, cocoa = true }

local sdl = {}            -- { buttons = fn() -> bool|nil, driver = string|nil }

local function loadSDL()
  local ok, ffi = pcall(require, "ffi")
  if not ok then return end
  local cdefOk = pcall(ffi.cdef, [[
    uint32_t SDL_GetGlobalMouseState(int *x, int *y);
    const char *SDL_GetCurrentVideoDriver(void);
  ]])
  if not cdefOk then return end   -- already declared by someone else is fine too: try the lookups below
  local libs = { ffi.C }
  for _, name in ipairs({ "SDL2", "SDL2.dll", "libSDL2-2.0.so.0", "libSDL2.so", "SDL2.framework/SDL2", "libSDL2.dylib" }) do
    local l = select(2, pcall(ffi.load, name))
    if type(l) == "userdata" or type(l) == "cdata" then libs[#libs + 1] = l end
  end
  for _, lib in ipairs(libs) do
    local good, driver = pcall(function() local s = lib.SDL_GetCurrentVideoDriver(); return s ~= nil and ffi.string(s) or nil end)
    if good and driver then
      sdl.driver = driver
      sdl.buttons = function()
        local b = lib.SDL_GetGlobalMouseState(nil, nil)
        return b % 2 == 1                     -- SDL_BUTTON_LMASK is bit 0
      end
      return
    end
  end
end

local injected
function Freeze.inject(t) injected = t end

local function leftDown()
  local src = injected or sdl
  if not (src.buttons and src.driver and Freeze.TRUSTED[src.driver]) then return nil end
  local ok, down = pcall(src.buttons)
  if ok then return down end
  return nil
end

function Freeze.endDetector()
  local src = injected or sdl
  if src.buttons and src.driver and Freeze.TRUSTED[src.driver] then return "sdl-global-mouse (" .. src.driver .. ")" end
  return "quiet-timer (" .. tostring(src.driver or "no SDL access") .. ")"
end

function Freeze.install(opts)
  opts = opts or {}
  if Freeze.installed or not (love and love.graphics and love.graphics.newCanvas) then return end
  Freeze.installed = true
  if not injected then loadSDL() end
  local gfx, timer = love.graphics, love.timer
  local realTime = (injected and injected.realTime) or timer.getTime
  local realStep = timer.step
  local origDraw, origUpdate, origResize = love.draw, love.update, love.resize
  local frozenUpdate = opts.frozenUpdate
  local snap
  local frozen, lastEvent = false, 0
  local off = false                -- a canvas could not be made: behave exactly as before

  local skew = 0
  timer.getRealTime = realTime
  timer.getTime = function() return realTime() - skew end
  if realStep then
    timer.step = function(...)
      local dt = realStep(...)
      if type(dt) ~= "number" then return dt end
      if frozen then skew = skew + dt; return math.min(dt, Freeze.MAX_STEP) end   -- the clock stands still while frozen
      if dt > Freeze.MAX_STEP then skew = skew + (dt - Freeze.MAX_STEP); return Freeze.MAX_STEP end
      return dt
    end
  end

  local function newSnap(w, h)
    local ok, c = pcall(gfx.newCanvas, w, h)
    if not ok or not c then off = true; return nil end
    c:setFilter("linear", "linear")
    return c
  end

  function Freeze.isFrozen() return frozen end

  love.resize = function(w, h)
    if off or not snap then
      if origResize then return origResize(w, h) end   -- first sizing at start-up: nothing to freeze on
      return
    end
    frozen = true
    lastEvent = realTime()
  end

  local function dragOver()
    local now = realTime()
    if now - lastEvent >= Freeze.FAILSAFE then return true end
    local down = leftDown()
    if down == nil then return now - lastEvent >= Freeze.QUIET end   -- no button signal on this driver
    return not down
  end

  love.update = function(dt)
    if frozen then
      if dragOver() then
        frozen = false
        snap = nil                                   -- rebuilt at the new size on the next draw
        if origResize then origResize(gfx.getDimensions()) end
      elseif frozenUpdate then
        return frozenUpdate(dt)                      -- only the bridge to the other windows keeps running
      else
        return
      end
    end
    if origUpdate then return origUpdate(dt) end
  end

  love.draw = function()
    if off then if origDraw then return origDraw() end return end
    local w, h = gfx.getDimensions()
    if frozen and snap then
      gfx.setColor(1, 1, 1, 1)
      gfx.draw(snap, 0, 0, 0, w / snap:getWidth(), h / snap:getHeight())
      return
    end
    if not snap or snap:getWidth() ~= w or snap:getHeight() ~= h then
      snap = newSnap(w, h)
      if not snap then if origDraw then return origDraw() end return end
    end
    local prev = gfx.getCanvas()
    gfx.setCanvas({ snap, stencil = true })
    gfx.clear(0, 0, 0, 1, true, true)
    local ok, err = pcall(origDraw)
    gfx.setCanvas(prev)
    gfx.setColor(1, 1, 1, 1)
    gfx.draw(snap, 0, 0)
    if not ok then error(err, 0) end
  end

end

return Freeze
