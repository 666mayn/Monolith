-- tests/test_code_framerate_menu.lua : Code page Options > VSync / Frame Limit (menu, rules, saving, loading).
--   texlua tests/test_code_framerate_menu.lua    (from the Monolith folder)
-- the Code tool's file explorer (suite/explorer.lua) + the exports/ access in suite/glue.lua,
-- against a mocked LOVE over a real temp folder.   texlua tests/test_explorer.lua   (from the Monolith folder; Linux/macOS)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local ROOT = "/tmp/monolith_options_test"
os.execute(("rm -rf %s && mkdir -p %s/my_projects/other %s/my_projects/demo/scripts %s/my_projects/demo/assets %s/ultimate_ui/exports/ui %s/save"):format(ROOT, ROOT, ROOT, ROOT, ROOT, ROOT))
local function put(rel, text) local f = assert(io.open(ROOT .. "/" .. rel, "wb")); f:write(text); f:close() end
put("my_projects/demo/main.lua", "print(1)\n")
put("my_projects/demo/scripts/player.lua", "return {}\n")
put("my_projects/demo/assets/icon.png", "\137PNG")
put("my_projects/demo/.hidden", "x")
put("my_projects/other/main.lua", "x")
put("ultimate_ui/exports/ui/main_menu.lua", "return 1\n")
put("ultimate_ui/exports/ui/page_texts.lua", "return 2\n")
put("ultimate_ui/exports/README.md", "# hi\n")

local function isDir(p) local r = os.execute(("[ -d '%s' ]"):format(p)); return r == true or r == 0 end
local fontCache = {}
local function mkFont(path, px)
  local h = 12 + (type(path) == "string" and (#path % 7) * 3 or 0)
  fontCache[path] = fontCache[path] or { path = path, getWidth = function(_, t) return #t * 8 end, getHeight = function() return h end, setFilter = function() end }
  return fontCache[path]
end
local font = { getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = function() end }
love = {
  graphics = setmetatable({ newFont = function(path, px) return mkFont(path, px) end, getDimensions = function() return 1280, 720 end }, { __index = function() return function() end end }),
    keyboard = { isDown = function() return false end, hasKeyRepeat = function() return false end, setKeyRepeat = function() end },
    mouse = { getPosition = function() return 10, 100 end },
    timer = { getTime = function() return 0 end },
    event = { quit = function() end },
    window = { setTitle = function() end },
  system = { getOS = function() return "Linux" end },
  filesystem = {
    getSource = function() return ROOT end, getSaveDirectory = function() return ROOT .. "/save" end,
    getInfo = function(p)
      if p:match("^ultimate_ui/fonts/") then return { type = "file", modtime = 1, size = 1 } end
      local full = ROOT .. "/" .. p
      if p:match("^monolith_code_options") then full = ROOT .. "/save/" .. p end
      local f = io.open(full, "rb")
      if f then local isd = f:read(0) == nil and isDir(full); f:close(); if isd then return { type = "directory" } end return { type = "file", modtime = 1, size = 1 } end
      if isDir(full) then return { type = "directory" } end
    end,
    read = function(p) local f = io.open(ROOT .. (p:match("^monolith_code_options") and "/save/" or "/") .. p, "rb"); if not f then return nil, "no" end local s = f:read("a"); f:close(); return s end,
    write = function(p, s) local f = assert(io.open(ROOT .. '/save/' .. p, 'wb')); f:write(s); f:close(); return true end,
    getDirectoryItems = function(d)
      local out, h = {}, io.popen(("ls -1 '%s/%s' 2>/dev/null"):format(ROOT, d))
      for l in h:lines() do out[#out + 1] = l end h:close() return out
    end,
  },
}


local glue = require("suite.glue")
glue.setFontSize(16)
local View = require("code").View
local Code = require("suite.tools.code")
local shell; shell = { toast = function() end, openProject = function(n) return glue.setProject(n) end, canOpenProject = function() return true end,
  pickProject = function() end, prompt = function(o) shell.lastPrompt = o end }
Code.load(shell); Code.layout(0, 0, 1280, 720); Code.enter()
local function frame() Code.update(0.016); Code.draw(0, 0, 1280, 720) end
local function key(k, mods) Code.keypressed(k, k, false, mods or {}); frame() end
local function near(a, b) return math.abs(a - b) < 0.01 end
local function saved() local f = io.open(ROOT .. "/save/monolith_code_options.txt"); if not f then return "" end local s = f:read("a"); f:close(); return s end
frame()

-- ============================================================ VSync + Frame Limit menu ==
local FrameRate = require("suite.framerate")
local function row(menu, label) for _, it in ipairs(Code.menuItems(menu)) do if it.label == label then return it end end end
local function rows(it) return it.sub() end
local function labels(list) local t = {} for _, it in ipairs(list) do t[#t + 1] = it.label end return table.concat(t, ",") end

local vs, fl = row("Options", "VSync"), row("Options", "Frame Limit")
ok("Options has a VSync row", vs ~= nil)
ok("Options has a Frame Limit row", fl ~= nil)
eq("VSync flyout is On / Off", labels(rows(vs)), "On,Off")
eq("Frame Limit flyout is exactly the five limits", labels(rows(fl)), "60 fps,144 fps,240 fps,360 fps,500 fps")
for _, it in ipairs(rows(fl)) do ok("no unlimited row: " .. it.label, not it.label:lower():find("unlim") and not it.label:lower():find("off")) end
eq("VSync starts On", vs.key, "On")
eq("Frame Limit row is disabled while VSync is On", fl.enabled, false)
eq("greyed row shows no extra text (menu width unchanged)", fl.key, "")
ok("and carries the reason", fl.note and fl.note:find("VSync Off", 1, true))
for _, it in ipairs(rows(fl)) do eq("limit row disabled while VSync On: " .. it.label, it.enabled, false) end

-- a disabled Frame Limit row cannot be opened (keyboard): VSync is row 8 -> Down skips Frame Limit and wraps to row 1
key("o", { alt = true }); for _ = 1, 7 do key("down") end
eq("Down x7 lands on VSync, Down again skips the disabled Frame Limit", (function() key("down"); key("right"); return "ok" end)(), "ok")
eq("no limit was changed by trying", FrameRate.limit(), 60)
key("escape"); key("escape")

-- clicking the greyed row explains itself and changes nothing
do
  local toasts = {}
  local oldToast = shell.toast
  shell.toast = function(text) toasts[#toasts + 1] = text end
  local lh = glue.host.lineHeight
  local th, rowH = lh + 6, lh + 6
  local x = 0
  for _, n in ipairs({ "File", "Edit", "View", "Run" }) do x = x + glue.textWidth(n) + 20 end
  Code.mousepressed(x + 5, 3, 1, 1); frame()                                  -- open Options
  Code.mousepressed(x + 5, th + 2 + 8 * rowH + rowH / 2, 1, 1); frame()       -- row 9: Frame Limit
  ok("clicking the greyed Frame Limit row toasts the reason", toasts[#toasts] and toasts[#toasts]:find("VSync", 1, true))
  eq("and the limit is untouched", FrameRate.limit(), 60)
  key("escape")
  shell.toast = oldToast
end

-- keyboard: VSync > Off
key("o", { alt = true }); for _ = 1, 7 do key("down") end
key("right"); key("down"); key("return")
eq("VSync Off through the menu", FrameRate.vsyncOn(), false)
ok("saved vsync=off", saved():find("vsync=off", 1, true) ~= nil)
ok("saved a framelimit line", saved():find("framelimit=60", 1, true) ~= nil)

fl = row("Options", "Frame Limit")
eq("Frame Limit enabled with VSync Off", fl.enabled, true)
eq("shows the current limit", fl.key, "60")
for _, it in ipairs(rows(fl)) do eq("row enabled: " .. it.label, it.enabled, true) end
eq("60 is marked current", rows(fl)[1].key, "current")

-- keyboard: Frame Limit > 240 (Down from VSync lands on Frame Limit now)
key("o", { alt = true }); for _ = 1, 8 do key("down") end
key("right"); key("down"); key("down"); key("return")
eq("Frame Limit 240 through the menu", FrameRate.limit(), 240)
ok("saved framelimit=240", saved():find("framelimit=240", 1, true) ~= nil)
eq("240 now marked current", rows(row("Options", "Frame Limit"))[3].key, "current")

-- the row refuses an out-of-list limit even if something calls it directly
for _, bad in ipairs({ 0, 1000, 5000, math.huge, "unlimited" }) do eq("direct setLimit refuses " .. tostring(bad), FrameRate.setLimit(bad), false) end
eq("limit still 240", FrameRate.limit(), 240)

-- back On: the limit is kept but locked again
key("o", { alt = true }); for _ = 1, 7 do key("down") end
key("right"); key("return")
eq("VSync On through the menu", FrameRate.vsyncOn(), true)
eq("limit kept", FrameRate.limit(), 240)
eq("Frame Limit disabled again", row("Options", "Frame Limit").enabled, false)

-- a VSync change the display refuses (with or without a reason) never shows "nil" in the toast
do
  local toasts, oldToast, oldSet = {}, shell.toast, FrameRate.setVSync
  shell.toast = function(text) toasts[#toasts + 1] = text end
  FrameRate.setVSync = function() return false end          -- refuses, gives no reason
  key("o", { alt = true }); for _ = 1, 7 do key("down") end
  key("right"); key("down"); key("return")
  local msg = toasts[#toasts] or ""
  ok("a refused VSync change toasts", msg:find("VSync", 1, true) ~= nil)
  ok("... never printing nil", msg:find("nil", 1, true) == nil)
  ok("... and says why", msg:find("did not take the VSync change", 1, true) ~= nil)
  FrameRate.setVSync, shell.toast = oldSet, oldToast
  eq("VSync is still On after the refusal", FrameRate.vsyncOn(), true)
end

-- a saved file is honoured on the next start; garbage in it can only become 60
local function writeOptions(text) local f = assert(io.open(ROOT .. "/save/monolith_code_options.txt", "wb")); f:write(text); f:close() end
writeOptions("theme=onyx\nvsync=off\nframelimit=360\n")
Code.load(shell)
eq("saved vsync=off restored", FrameRate.vsyncOn(), false)
eq("saved framelimit=360 restored", FrameRate.limit(), 360)
writeOptions("vsync=off\nframelimit=unlimited\n")
Code.load(shell)
eq("framelimit=unlimited in the file -> 60 and still capped", FrameRate.limit(), 60)
eq("VSync stays Off, so the cap applies", FrameRate.limiterActive(), true)
writeOptions("vsync=off\nframelimit=0\n")
Code.load(shell)
eq("framelimit=0 -> 60", FrameRate.limit(), 60)
writeOptions("vsync=off\nframelimit=99999\n")
Code.load(shell)
eq("framelimit=99999 -> 60", FrameRate.limit(), 60)
writeOptions("vsync=off\n")
Code.load(shell)
eq("vsync=off with no limit line -> 60", FrameRate.limit(), 60)
writeOptions("theme=onyx\n")
Code.load(shell)
eq("no vsync line -> On", FrameRate.vsyncOn(), true)

print(("code framerate menu: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
