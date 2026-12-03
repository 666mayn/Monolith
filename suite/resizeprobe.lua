-- suite/resizeprobe.lua : OPTIONAL diagnostic, off unless MONOLITH_PROFILE=1 is set in the environment.
--   MONOLITH_PROFILE=1 love .        then drag a window edge for a few seconds and close it.
-- While the window is being resized it appends one line per half second to resize_profile.txt in the save
-- folder (it is also printed to the terminal). Each line splits the frame time into:
--   resize  our love.resize handler          update / draw  our code
--   present love.graphics.present: the driver / compositor / vsync wait (NOT our code)
-- plus GPU texture memory and canvas count, which jump or keep growing when canvases are being leaked.
local Probe = {}

function Probe.install()
  if os.getenv("MONOLITH_PROFILE") ~= "1" then return end
  local gfx = love.graphics
  local timer = { getTime = function() return (love.timer.getRealTime or love.timer.getTime)() end }
  local sum, mx = { resize = 0, update = 0, draw = 0, present = 0 }, { resize = 0, update = 0, draw = 0, present = 0 }
  local frames, resizes, lastLine = 0, 0, timer.getTime()
  local resized = false
  local FILE = "resize_profile.txt"
  love.filesystem.write(FILE, "")

  local function wrap(tbl, name, key)
    local orig = tbl[name]
    if not orig then return end
    tbl[name] = function(...)
      local t0 = timer.getTime()
      local a, b, c, d = orig(...)
      local dt = timer.getTime() - t0
      sum[key] = sum[key] + dt
      if dt > mx[key] then mx[key] = dt end
      return a, b, c, d
    end
  end
  wrap(love, "update", "update")
  wrap(love, "draw", "draw")
  wrap(gfx, "present", "present")

  local origResize = love.resize
  love.resize = function(...)
    resizes = resizes + 1
    resized = true
    if origResize then return origResize(...) end
  end
  wrap(love, "resize", "resize")

  local origPresent = gfx.present
  gfx.present = function(...)
    frames = frames + 1
    local r = origPresent(...)
    local now = timer.getTime()
    if now - lastLine >= 0.5 then
      if resized then
        local w, h = gfx.getDimensions()
        local st = gfx.getStats()
        local n = math.max(1, frames)
        local line = ("%7.2f  %dx%d  resizeEvents=%d frames=%d | avg ms: resize=%.2f update=%.2f draw=%.2f present=%.2f | max ms: draw=%.1f present=%.1f | gpuTexMB=%.0f canvases=%d lua=%.0fMB"):format(
          now, w, h, resizes, frames, sum.resize * 1000 / n, sum.update * 1000 / n, sum.draw * 1000 / n, sum.present * 1000 / n,
          mx.draw * 1000, mx.present * 1000, (st.texturememory or 0) / 1048576, st.canvases or 0, collectgarbage("count") / 1024)
        print(line)
        pcall(love.filesystem.append, FILE, line .. "\n")
      end
      for k in pairs(sum) do sum[k], mx[k] = 0, 0 end
      frames, resizes, resized, lastLine = 0, 0, false, now
    end
    return r
  end
  print("[monolith] resize profiler on: writing " .. love.filesystem.getSaveDirectory() .. "/" .. FILE)
end

return Probe
