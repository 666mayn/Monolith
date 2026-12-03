-- suite/resizefreeze.lua : freeze the whole window on a snapshot while it is being resized.
--
-- Dragging a window edge fires a resize event on nearly every frame. Re-laying out and redrawing every tool at
-- each new size is what made resizing (pop-out windows especially) lag. Instead:
--   * every normal frame is drawn into one offscreen canvas and that canvas is drawn to the screen
--     (one extra full-screen blit; the canvas IS the snapshot);
--   * on a resize event the app stops: love.draw only draws the last snapshot, stretched to the new window size,
--     and love.resize is NOT forwarded;
--   * when no resize event has arrived for SETTLE seconds AND the pointer is back over the window (or HOLD
--     seconds have passed), the app gets ONE love.resize with the final size and normal drawing resumes.
--     Holding the edge still stops the events but not the drag: the pointer is still on the border.
-- It wraps the global love.draw / love.update / love.resize after main.lua defined them, so every tool
-- (existing and future) gets it without knowing about it. Shell.update keeps running (pop-out bridge, timers).
local Freeze = {}

Freeze.SETTLE = 0.2   -- seconds without a resize event before the app is resized for real...
Freeze.HOLD = 1.5     -- ...unless the pointer is still outside the window (an edge drag held still: LOVE cannot
                      -- see the button, only that the pointer is on the border): then wait this long instead

function Freeze.install()
  if Freeze.installed or not (love and love.graphics and love.graphics.newCanvas) then return end
  Freeze.installed = true
  local gfx, timer = love.graphics, love.timer
  local origDraw, origUpdate, origResize = love.draw, love.update, love.resize
  local snap                       -- canvas holding the last frame
  local frozen, lastEvent = false, 0
  local off = false                -- a canvas could not be made: behave exactly as before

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
    lastEvent = timer.getTime()
  end

  love.update = function(dt)
    local quiet = timer.getTime() - lastEvent
    local dragging = false
    if frozen and quiet >= Freeze.SETTLE and quiet < Freeze.HOLD then
      local win = love.window
      dragging = win and win.hasMouseFocus and not win.hasMouseFocus() or false
    end
    if frozen and quiet >= Freeze.SETTLE and not dragging then
      frozen = false
      snap = nil                                      -- rebuilt at the new size on the next draw
      if origResize then origResize(gfx.getDimensions()) end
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
