-- tools/profile_gc.lua : Monolith-Patch-3 measuring tool (NOT a test).  lua tools/profile_gc.lua [frames]   (from the Monolith folder)
-- Runs each tool's real update+draw loop against a no-allocation mock LOVE and reports, per tool:
--   KB allocated per frame (collector stopped, so every byte counts) and live KB after a full collect
--   before/after a long run (a steady climb = something is held on to).
package.path = "./?.lua;./?/init.lua;" .. package.path
local FRAMES = tonumber(arg and arg[1]) or 300
local SAVE = "/tmp/monolith_profile_save"; os.execute("rm -rf " .. SAVE .. " && mkdir -p " .. SAVE)
local function noop() end
local function isDir(p) local r = os.execute(("[ -d '%s' ]"):format(p)); return r == true or r == 0 end
local font = { getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = noop,
  getWrap = function() return 0, { "" } end, getAscent = function() return 10 end, getDescent = function() return 3 end,
  getBaseline = function() return 10 end, getLineHeight = function() return 1 end, setLineHeight = noop }
local gfx = setmetatable({
  newFont = function() return font end, getFont = function() return font end, getDimensions = function() return 1280, 720 end,
  getWidth = function() return 1280 end, getHeight = function() return 720 end,
  getScissor = function() return 0, 0, 1280, 720 end, getColor = function() return 1, 1, 1, 1 end,
  getLineWidth = function() return 1 end, getCanvas = function() return nil end, getShader = function() return nil end,
  getSystemLimits = function() return {} end, getSupported = function() return {} end, isSupported = function() return false end,
  getBlendMode = function() return "alpha", "alphamultiply" end, getLineStyle = function() return "smooth" end,
  getDPIScale = function() return 1 end, getPixelDimensions = function() return 1280, 720 end,
  newCanvas = function() return setmetatable({ getDimensions = function() return 1280, 720 end, getWidth = function() return 1280 end, getHeight = function() return 720 end }, { __index = function() return noop end }) end,
  newImage = function() return setmetatable({ getWidth = function() return 8 end, getHeight = function() return 8 end, getDimensions = function() return 8, 8 end }, { __index = function() return noop end }) end,
  newQuad = function() return {} end, newShader = function() error("no shader in mock") end,
}, { __index = function() return noop end })
love = {
  _version_major = 11,
  graphics = gfx,
  system = { getOS = function() return "Linux" end, getClipboardText = function() return "" end, setClipboardText = noop },
  filesystem = {
    getSource = function() return "." end, getSaveDirectory = function() return SAVE end, isFused = function() return false end,
    getExecutablePath = function() return "/usr/bin/love" end,
    getInfo = function(p)
      if p:match("^monolith_") then p = SAVE .. "/" .. p end
      local f = io.open(p, "rb"); if f then f:close(); return { type = isDir(p) and "directory" or "file", modtime = 1, size = 1 } end
      if isDir(p) then return { type = "directory" } end
    end,
    read = function(p) local f = io.open(p:match("^monolith_") and (SAVE .. "/" .. p) or p, "rb"); if not f then return nil, "no" end local s = f:read("a"); f:close(); return s end,
    write = function(p, s) local f = io.open(SAVE .. "/" .. p, "wb"); if f then f:write(s); f:close() end return true end,
    remove = noop, createDirectory = noop,
    getDirectoryItems = function(d) local out, h = {}, io.popen(("ls -1 '%s' 2>/dev/null"):format(d)); for l in h:lines() do out[#out + 1] = l end h:close() return out end,
  },
  window = { setTitle = noop, getPosition = function() return 0, 0, 1 end, getDisplayCount = function() return 1 end,
    getDesktopDimensions = function() return 1920, 1080 end, getFullscreen = function() return false end, isMinimized = function() return false end,
    setFullscreen = function() return true end, getMode = function() return 1280, 720, {} end, setMode = function() return true end,
    getDPIScale = function() return 1 end, getVSync = function() return 1 end, hasFocus = function() return true end },
  keyboard = { isDown = function() return false end, hasKeyRepeat = function() return false end, setKeyRepeat = noop, isScancodeDown = function() return false end },
  mouse = { getPosition = function() return 640, 360 end, setRelativeMode = noop, isDown = function() return false end,
    setVisible = noop, isVisible = function() return true end, getX = function() return 640 end, getY = function() return 360 end,
    newCursor = function() return {} end, setCursor = noop, getSystemCursor = function() return {} end },
  joystick = { getJoysticks = function() return {} end },
  event = { quit = noop, pump = noop, poll = function() return function() end end },
  timer = { getTime = function() return os.clock() end, getDelta = function() return 0.016 end, step = noop, sleep = noop, getFPS = function() return 60 end },
  audio = setmetatable({ newSource = function() return setmetatable({}, { __index = function() return noop end }) end }, { __index = function() return noop end }),
  sound = setmetatable({}, { __index = function() return noop end }),
  image = setmetatable({}, { __index = function() return noop end }),
  video = setmetatable({}, { __index = function() return noop end }),
  data = setmetatable({}, { __index = function() return noop end }),
  math = { random = math.random, newTransform = function() return setmetatable({}, { __index = function() return noop end }) end },
}
local WHERE = arg and arg[2] == "where"; arg = nil

local Shell = require("suite.shell")
local glue = require("suite.glue")
Shell.register(require("suite.tools.code"))
Shell.register(require("suite.tools.map"))
Shell.register(require("suite.tools.ui"))
Shell.register(require("suite.tools.build"))
Shell.load({ "--windowed", "--project=demo_project" })
Shell.resize(1280, 720)

local function frame() Shell.update(0.016); Shell.draw() end
local function kb() return collectgarbage("count") end
local function live() collectgarbage(); collectgarbage(); return kb() end

local function measure(label, setup)
  if setup then setup() end
  for _ = 1, 30 do frame() end                       -- warm up (caches, lazy init)
  local l0 = live()
  collectgarbage("stop")
  local m0 = kb()
  for _ = 1, FRAMES do frame() end
  local perFrame = (kb() - m0) / FRAMES
  collectgarbage("restart")
  for _ = 1, FRAMES * 3 do frame() end
  local l1 = live()
  print(("%-34s %8.2f KB/frame   live %8.1f -> %8.1f KB  (%+.1f)"):format(label, perFrame, l0, l1, l1 - l0))
  return perFrame
end

-- allocation attribution: `lua tools/profile_gc.lua 200 where` samples the running line every 100 VM instructions and
-- credits it with the memory allocated since the previous sample (collector stopped), then prints the top lines.
local function attribute(label, fn, n)
  local acc, last, getinfo = {}, 0, debug.getinfo
  collectgarbage("stop"); last = collectgarbage("count")
  debug.sethook(function()
    local now = collectgarbage("count"); local d = now - last; last = now
    if d > 0 then local i = getinfo(2, "Sl"); if i then local k = i.short_src .. ":" .. (i.currentline or 0); acc[k] = (acc[k] or 0) + d end end
  end, "", 100)
  for _ = 1, n do fn() end
  debug.sethook(); collectgarbage("restart")
  local rows = {}; local tot = 0
  for k, v in pairs(acc) do rows[#rows + 1] = { k, v }; tot = tot + v end
  table.sort(rows, function(a, b) return a[2] > b[2] end)
  print(("-- top allocation sites: %s  (%.1f KB/frame sampled)"):format(label, tot / n))
  for i = 1, math.min(8, #rows) do print(("   %7.2f KB/frame  %s"):format(rows[i][2] / n, rows[i][1])) end
end

print(("frames per measurement: %d    (Lua %s)"):format(FRAMES, _VERSION))
local results = {}
for _, id in ipairs({ "code", "map", "ui", "build" }) do
  results[id] = measure("idle: " .. id, function() Shell.switch(id) end)
end
-- the Code tool with a real file open, the panel open, and typing / cursor movement
Shell.switch("code")
local Code = require("suite.tools.code")
Code.open("./my_projects/demo_project/main.lua")
measure("code: file open (demo main.lua)")
for _, k in ipairs({ "ctrl+`" }) do pcall(Shell.keypressed, "`", "`", false) end
local keys = { "down", "down", "right", "right", "up", "left" }
local i = 0
measure("code: moving the cursor each frame", function() end)
local function typing() i = i + 1; Shell.keypressed(keys[i % #keys + 1], keys[i % #keys + 1], false) end
do
  collectgarbage("stop"); local m0 = kb()
  for _ = 1, FRAMES do typing(); frame() end
  print(("%-34s %8.2f KB/frame"):format("code: key + frame", (kb() - m0) / FRAMES)); collectgarbage("restart")
end
do
  collectgarbage("stop"); local m0 = kb()
  for n = 1, FRAMES do Shell.textinput(string.char(97 + n % 26)); frame() end
  print(("%-34s %8.2f KB/frame"):format("code: typing a letter + frame", (kb() - m0) / FRAMES)); collectgarbage("restart")
end

if arg_where or (... == "where") then end
if WHERE then
  for _, id in ipairs({ "code", "map", "build", "ui" }) do
    Shell.switch(id); for _ = 1, 30 do frame() end
    attribute("idle " .. id, frame, 100)
  end
  Shell.switch("code")
  local c = 0
  attribute("code: typing", function() c = c + 1; Shell.textinput(string.char(97 + c % 26)); frame() end, 100)
end
