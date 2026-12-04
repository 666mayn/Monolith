local M = {}

function M.classify(width, height)
  local a = width / math.max(height, 1)
  if a < 1 then return "portrait", a
  elseif a < 1.5 then return "narrow", a
  elseif a < 1.9 then return "standard", a
  elseif a < 2.2 then return "wide", a
  elseif a < 3.0 then return "ultrawide", a
  end
  return "superwide", a
end

function M.list(lv)
  lv = lv or love
  local result = {}
  for i = 1, lv.window.getDisplayCount() do
    local w, h = lv.window.getDesktopDimensions(i)
    local class, aspect = M.classify(w, h)
    result[i] = {
      index = i, width = w, height = h, class = class, aspect = aspect,
      name = lv.window.getDisplayName and lv.window.getDisplayName(i) or ("Display " .. i),
    }
  end
  return result
end

function M.centerRegion(width, height, maxAspect)
  maxAspect = maxAspect or 16 / 9
  local w = math.min(width, math.floor(height * maxAspect + 0.5))
  return math.floor((width - w) / 2), 0, w, height
end

function M.viewport(vw, vh, width, height, opts)
  opts = opts or {}
  local base = vw / vh
  local minAspect = opts.minAspect or base
  local maxAspect = math.max(opts.maxAspect or 32 / 9, minAspect)
  local aspect = math.max(minAspect, math.min(maxAspect, width / math.max(height, 1)))
  local lw, lh
  if aspect >= base then lw, lh = vh * aspect, vh else lw, lh = vw, vw / aspect end
  local scale = math.min(width / lw, height / lh)
  local view = {
    width = lw, height = lh, scale = scale,
    screenWidth = lw * scale, screenHeight = lh * scale,
  }
  view.x = (width - view.screenWidth) / 2
  view.y = (height - view.screenHeight) / 2
  function view.toVirtual(x, y) return (x - view.x) / scale, (y - view.y) / scale end
  function view.toScreen(x, y) return x * scale + view.x, y * scale + view.y end
  return view
end

function M.clampGeometry(lv, g)
  local count = lv.window.getDisplayCount()
  local display = g.display
  if display < 1 or display > count then display = 1 end
  local dw, dh = lv.window.getDesktopDimensions(display)
  local w = math.max(200, math.min(g.w, dw))
  local h = math.max(150, math.min(g.h, dh))
  local x = math.max(0, math.min(g.x, dw - w))
  local y = math.max(math.min(30, dh - h), math.min(g.y, dh - h))
  return { display = display, x = math.floor(x), y = math.floor(y),
           w = math.floor(w), h = math.floor(h) }
end

function M.goNative(lv, index)
  lv = lv or love
  if not index then
    local _, _, current = lv.window.getPosition()
    index = current
  end
  local w, h = lv.window.getDesktopDimensions(index)
  return lv.window.updateMode(w, h, {
    fullscreen = true, fullscreentype = "desktop", display = index,
  })
end

return M
