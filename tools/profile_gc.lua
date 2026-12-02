-- tools/profile_gc.lua : Monolith-Patch-3 measuring tool (NOT a test).  lua tools/profile_gc.lua [frames]   (from the Monolith folder)
-- Runs each tool's real update+draw loop against a no-allocation mock LOVE and reports, per tool:
--   KB allocated per frame (collector stopped, so every byte counts) and live KB after a full collect
--   before/after a long run (a steady climb = something is held on to).
package.path = "./?.lua;./?/init.lua;" .. package.path
local FRAMES = tonumber(arg and arg[1]) or 300
local NOWAVE = arg and arg[3] == "nowave"      -- Patch-3 setup: no shader, wave background off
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
  newQuad = function() return setmetatable({}, { __index = function() return noop end }) end, newShader = function()
    if NOWAVE then error("no shader in mock") end
    return setmetatable({ send = noop, getWarnings = function() return "" end }, { __index = function() return noop end })
  end,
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


------------------------------------------------------------------------------------------------ Patch-4 runs --
-- What Patch 3 could not measure: the wave background ON (Lua side only: the mock has no GPU, so shader/canvas cost is
-- NOT in these numbers), pop-out open/close, a game running with console output, and a triggered error.
local function silently(fn, ...) local rp = print; print = noop; local ok, a, b = pcall(fn, ...); print = rp; if not ok then error(a, 0) end return a, b end
local WaveBG = require("suite.wavebg")
local savedLevel = WaveBG.level()

print("\n-- Patch-4: wave background (" .. (NOWAVE and "OFF: nowave" or "ON") .. ")")
if not NOWAVE then
  WaveBG.setLevel("medium")
  Shell.switch("code")
  print(("   wave.on() = %s"):format(tostring(WaveBG.on())))
  measure("wave ON: idle code", function() end)
  do
    collectgarbage("stop"); local m0 = kb()
    for n = 1, FRAMES do Shell.textinput(string.char(97 + n % 26)); frame() end
    print(("%-34s %8.2f KB/frame"):format("wave ON: typing a letter + frame", (kb() - m0) / FRAMES)); collectgarbage("restart")
  end
  WaveBG.setLevel("off")
  measure("wave OFF (same file): idle code", function() end)
  WaveBG.setLevel("medium")
end

-- pop-out: the launch is faked (no second process), so this is the host side of open -> (window never arrives) -> cancel,
-- plus the snapshot every pop-out takes. canPopOut needs LuaSocket and a writable save folder.
print("\n-- Patch-4: pop-out open / close")
do
  local po = Shell.popout()
  if not (po and po.canPopOut) then
    print("   skipped: pop-out bridge not available here (needs LuaSocket)")
  else
    local md = require("libs.multidisplay")
    local realLaunch = md.spawn.launch
    md.spawn.launch = function() return true end
    local CYCLES = math.max(50, FRAMES)
    local function cycle(id)
      silently(Shell.popOut, id); for _ = 1, 3 do frame() end
      silently(Shell.dock, id);   for _ = 1, 3 do frame() end
    end
    for _ = 1, 10 do cycle("map") end
    local l0 = live(); collectgarbage("stop"); local m0 = kb()
    for n = 1, CYCLES do cycle(n % 2 == 0 and "map" or "build") end
    local per = (kb() - m0) / (CYCLES * 7); collectgarbage("restart")
    local l1 = live()
    print(("%-34s %8.2f KB/frame   live %8.1f -> %8.1f KB  (%+.1f)  [%d open+cancel cycles, 7 frames each]"):format("pop-out open/cancel cycles", per, l0, l1, l1 - l0, CYCLES))
    print(("   statuses after: map=%s build=%s"):format(po:status("map"), po:status("build")))
    md.spawn.launch = realLaunch
  end
end

-- a running game with console output: a fake `love` that prints a lot, then exits (so the exit line is read too)
print("\n-- Patch-4: running game with console output")
local FAKE = "/tmp/monolith_profile_fake_love.sh"
local function fakeLove(body) local f = assert(io.open(FAKE, "wb")); f:write("#!/bin/sh\n" .. body .. "\n"); f:close(); os.execute("chmod +x " .. FAKE) end
local Code = require("suite.tools.code")
local function runningGame(label, body, n)
  fakeLove(body)
  arg = { [-1] = FAKE, [0] = "." }
  Shell.switch("code")
  local l0 = live(); collectgarbage("stop"); local m0 = kb()
  silently(Shell.keypressed, "f5", "f5", false)                    -- Run Project
  local frames = 0
  for _ = 1, n do Shell.update(0.2); Shell.draw(); frames = frames + 1; os.execute("sleep 0.01") end
  local per = (kb() - m0) / frames; collectgarbage("restart")
  local l1 = live()
  arg = nil
  print(("%-34s %8.2f KB/frame   live %8.1f -> %8.1f KB  (%+.1f)  [%d frames]"):format(label, per, l0, l1, l1 - l0, frames))
end
runningGame("game: 3000 console lines",
  'i=0; while [ $i -lt 3000 ]; do echo "frame $i  some game output text to fill a console line"; i=$((i+1)); done; sleep 1', 120)
runningGame("game: spam (20000 lines, ~1 MB)",
  'i=0; while [ $i -lt 20000 ]; do echo "spam line number $i ........................................"; i=$((i+1)); done', 120)

print("\n-- Patch-4: triggered errors")
for _ = 1, 20 do   -- the game crashes with a traceback; the console shows file:line
  fakeLove("echo 'Error'; echo 'main.lua:2: boom'; echo 'stack traceback:'; echo \"\\t[C]: in function 'error'\"; exit 3")
  arg = { [-1] = FAKE, [0] = "." }
  Shell.switch("code"); silently(Shell.keypressed, "f5", "f5", false)
  for _ = 1, 12 do Shell.update(0.2); Shell.draw(); os.execute("sleep 0.01") end
  arg = nil
end
do
  collectgarbage("stop"); local m0 = kb()
  fakeLove("echo 'Error'; echo 'main.lua:2: boom'; exit 3"); arg = { [-1] = FAKE, [0] = "." }
  silently(Shell.keypressed, "f5", "f5", false)
  for _ = 1, 60 do Shell.update(0.2); Shell.draw() end
  arg = nil
  print(("%-34s %8.2f KB/frame"):format("game error: frames after crash", (kb() - m0) / 60)); collectgarbage("restart")
end
print(("%-34s live %8.1f KB after 21 crashing runs"):format("game error: live memory", live()))

-- a tool that throws every frame: the shell traps it, shows the fault, and keeps going (the fault is cleared on leave)
do
  local map = Shell.tool("map")
  local realDraw = map.draw
  map.draw = function() error("profile: kaboom") end
  silently(Shell.switch, "map")
  silently(function() for _ = 1, 30 do frame() end end)
  local l0 = live(); collectgarbage("stop"); local m0 = kb()
  silently(function() for _ = 1, FRAMES do frame() end end)
  local per = (kb() - m0) / FRAMES; collectgarbage("restart")
  local l1 = live()
  print(("%-34s %8.2f KB/frame   live %8.1f -> %8.1f KB  (%+.1f)  [fault: %s]"):format("tool fault every frame (map)", per, l0, l1, l1 - l0, tostring(map.fault ~= nil)))
  map.draw = realDraw
  silently(Shell.switch, "code")
  print(("   fault cleared after leaving: %s"):format(tostring(map.fault == nil)))
end

-- the long run: every tool, typing, wave ON, many frames; live memory before and after
print("\n-- Patch-4: long soak (all four tools, typing, wave " .. (NOWAVE and "off" or "on") .. ")")
do
  local N = FRAMES * 10
  Shell.switch("code"); for _ = 1, 30 do frame() end
  local l0 = live(); local t0 = os.clock(); collectgarbage("stop")
  local ids, allocated, blockStart = { "code", "map", "ui", "build" }, 0, kb()
  for n = 1, N do
    if n % 250 == 1 then silently(Shell.switch, ids[(n // 250) % 4 + 1]) end
    if n % 5 == 0 then Shell.textinput(string.char(97 + n % 26)) end
    frame()
    if n % 100 == 0 then                                  -- count this block's allocations, then collect
      allocated = allocated + (kb() - blockStart)
      collectgarbage("collect"); collectgarbage("stop"); blockStart = kb()
    end
  end
  local per = allocated / N; collectgarbage("restart")
  local l1 = live()
  print(("%-34s %8.2f KB/frame   live %8.1f -> %8.1f KB  (%+.1f)  [%d frames, %.1f s CPU]"):format("soak", per, l0, l1, l1 - l0, N, os.clock() - t0))
end
WaveBG.setLevel(savedLevel)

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
