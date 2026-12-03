-- tests/test_ui_tool.lua : the UI tool boots the FULL Ultimate_UI editor (sandbox + F11 widget editor)
-- against a mocked LOVE.   texlua tests/test_ui_tool.lua   (from the Monolith folder; Linux/macOS)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function ok(n, c) if c then passed = passed + 1 else failed = failed + 1; io.stderr:write("FAIL  " .. n .. "\n") end end

local SAVE = "/tmp/monolith_uitool_save"
os.execute("rm -rf " .. SAVE .. " && mkdir -p " .. SAVE)
local function isDir(p) return os.execute(("[ -d '%s' ]"):format(p)) == true or os.execute(("[ -d '%s' ]"):format(p)) == 0 end
local noop = function() end
local function anyfn() return setmetatable({}, { __index = function() return anyfn() end, __call = function() return 0 end }) end
local font = setmetatable({ getHeight = function() return 16 end, getWidth = function(_, s) return #tostring(s or "") * 8 end,
  getWrap = function(_, s) return #tostring(s or "") * 8, { tostring(s or "") } end, setFilter = noop, getAscent = function() return 12 end,
  getDescent = function() return 4 end, getBaseline = function() return 12 end, setLineHeight = noop, getLineHeight = function() return 1 end },
  { __index = function() return noop end })
local keysDown, listeners = {}, {}
love = {
  graphics = setmetatable({
    getDimensions = function() return 1920, 1080 end, getWidth = function() return 1920 end, getHeight = function() return 1080 end,
    newFont = function() return font end, getFont = function() return font end,
    newCanvas = function() return setmetatable({ getWidth = function() return 1920 end, getHeight = function() return 1080 end, setFilter = noop }, { __index = function() return noop end }) end,
    getStackDepth = function() return 0 end,
    getColor = function() return 1, 1, 1, 1 end, getLineWidth = function() return 1 end,
  }, { __index = function() return function() return nil end end }),
  mouse = setmetatable({ getPosition = function() return 0, 0 end, isDown = function() return false end }, { __index = function() return noop end }),
  keyboard = { isDown = function() return false end, setKeyRepeat = noop, hasKeyRepeat = function() return false end },
  joystick = { getJoysticks = function() return {} end },
  timer = { getTime = function() return 0 end, getFPS = function() return 60 end },
  audio = setmetatable({}, { __index = function() return function() return anyfn() end end }),
  sound = setmetatable({}, { __index = function() return function() return anyfn() end end }),
  video = setmetatable({}, { __index = function() return function() return anyfn() end end }),
  system = { getOS = function() return "Linux" end, getClipboardText = function() return "" end, setClipboardText = noop, openURL = noop },
  event = { quit = function(...) love._quit = { ... } end },
  window = { getDesktopDimensions = function() return 1920, 1080 end, getFullscreen = function() return true end,
    setFullscreen = function() return true end, getTitle = function() return "t" end, setTitle = noop, updateMode = noop,
    getMode = function() return 1920, 1080, {} end },
  data = {},
  filesystem = {
    getSource = function() return "." end, getSaveDirectory = function() return SAVE end,
    getInfo = function(p)
      local f = io.open(p, "rb"); if f then f:close(); return { type = "file", modtime = 1 } end
      f = io.open(SAVE .. "/" .. p, "rb"); if f then f:close(); return { type = "file", modtime = 1 } end
      if isDir(p) then return { type = "directory" } end
    end,
    read = function(p) local f = io.open(p, "rb") or io.open(SAVE .. "/" .. p, "rb"); if not f then return nil end local s = f:read("a"); f:close(); return s end,
    write = function(p, s) local f = io.open(SAVE .. "/" .. p, "wb"); if not f then return false end f:write(s); f:close(); return true end,
    createDirectory = function(p) os.execute("mkdir -p " .. SAVE .. "/" .. p) return true end,
    remove = function(p) os.remove(SAVE .. "/" .. p) return true end,
    load = function(p) local f = io.open(p, "rb") or io.open(SAVE .. "/" .. p, "rb"); if not f then return nil, "no file" end local s = f:read("a"); f:close(); return load(s, "@" .. p) end,
    getDirectoryItems = function(d)
      local out, h = {}, io.popen(("ls -1 '%s' 2>/dev/null"):format(d == "" and "." or d))
      for l in h:lines() do out[#out + 1] = l end h:close() return out
    end,
    lines = function() return function() end end,
  },
}
local realprint = print
print = noop

local shellStub = { toast = noop, back = function() shellStub.wentBack = true end }
local UI_TOOL = require("suite.tools.ui")
UI_TOOL.load(shellStub)
local glue = require("suite.glue")
pcall(glue.setFontSize, glue.DEFAULT_SIZE)
UI_TOOL.enter()
print = realprint
ok("UI tool boots the template (no failure)", UI_TOOL.fullscreen == true)
if not UI_TOOL.fullscreen then print(UI_TOOL.status()) end

local sandbox = package.loaded["ultimate_ui.sandbox"]
local editor = package.loaded["ultimate_ui.sandbox.editor"]
ok("the sandbox is loaded", sandbox ~= nil)
ok("the widget editor is loaded", editor ~= nil)
ok("love.* callbacks were NOT hijacked", love.keypressed == nil and love.update == nil and love.draw == nil)

-- ======== first-steps tutorial (Fix 7) + Options > Hints (Fix 8), through the real boot path ========
do
  local drawn = {}
  love.graphics.print  = function(str) drawn[#drawn + 1] = tostring(str) end
  love.graphics.printf = function(str) drawn[#drawn + 1] = tostring(str) end
  local function frameText() drawn = {}; UI_TOOL.update(0.016); UI_TOOL.draw(0, 0, 1920, 1080); return table.concat(drawn, "\n") end
  local tutorial = package.loaded["ultimate_ui.sandbox.tutorial"]
  ok("tutorial module is loaded by the sandbox", tutorial ~= nil)
  ok("unedited defaults: the tutorial shows on first boot", tutorial.visible() and frameText():find("UI EDITOR TIPS", 1, true) ~= nil)
  ok("... page 1 tells you F1 / F11", frameText():find("F11", 1, true) ~= nil)
  local r = tutorial._rects()
  ok("... it has NEXT and GOT IT", r and r.next and r.gotit)
  UI_TOOL.keypressed("f11", "f11", false)
  ok("... F11 still toggles edit mode with the card open", editor.active() == true)
  UI_TOOL.keypressed("f11", "f11", false)
  ok("... and leaves it again", editor.active() == false)
  UI_TOOL.mousepressed(r.next[1] + 2, r.next[2] + 2, 1)
  ok("clicking NEXT turns the page (shared state)", glue.hintState("ui").page == 2)
  glue.setHints(false)
  ok("Hints Off hides it in the UI tool", frameText():find("UI EDITOR TIPS", 1, true) == nil)
  glue.setHints(true)
  ok("Hints On brings it back from page 1", frameText():find("1 / 3", 1, true) ~= nil)
  r = tutorial._rects()
  UI_TOOL.mousepressed(r.gotit[1] + 2, r.gotit[2] + 2, 1)
  ok("GOT IT hides it for the session", glue.hintAllowed("ui") == false and frameText():find("UI EDITOR TIPS", 1, true) == nil)
  print = noop
  UI_TOOL.keypressed("f5", "f5", false)                -- restart the preview
  print = realprint
  tutorial = package.loaded["ultimate_ui.sandbox.tutorial"]
  editor = package.loaded["ultimate_ui.sandbox.editor"]      -- the restart loaded fresh modules
  sandbox = package.loaded["ultimate_ui.sandbox"]
  ok("... and a preview restart does not bring it back", frameText():find("UI EDITOR TIPS", 1, true) == nil)
  glue.setHints(true)                                  -- leave the shared state clean for the tests below
  love.graphics.print, love.graphics.printf = nil, nil
end

print = noop
local function frame() UI_TOOL.update(0.016); UI_TOOL.draw(0, 0, 1920, 1080) end
frame()
ok("edit mode starts off", editor.active() == false)
UI_TOOL.keypressed("f11", "f11", false)
ok("F11 turns the widget editor ON", editor.active() == true)
frame()
UI_TOOL.keypressed("f11", "f11", false)
ok("F11 turns it OFF again", editor.active() == false)
UI_TOOL.keypressed("f1", "f1", false); frame()
ok("F1 reaches the sandbox (panel does not throw)", true)
UI_TOOL.keypressed("f1", "f1", false)
-- jump to the keyboard page via F1 panel + 4, and back out
UI_TOOL.keypressed("f1", "f1", false); UI_TOOL.keypressed("4", "4", false); frame()
local mi = package.loaded["ultimate_ui.src.menu_input"] or package.loaded["ultimate_ui.menu_input"]
ok("F1 then 4 jumps to the Keyboard page", mi and mi.getCurrentScreenName() == "keyboard")
UI_TOOL.keypressed("f1", "f1", false)
-- F5 restarts the preview inside the tool, not LÖVE
love._quit = nil
UI_TOOL.keypressed("f5", "f5", false)
print = realprint
ok("F5 restarts the preview, not LÖVE", love._quit == nil and UI_TOOL.fullscreen == true)
ok("... and the editor is a fresh one that still works", package.loaded["ultimate_ui.sandbox.editor"] ~= nil)
print = noop
UI_TOOL.keypressed("f11", "f11", false)
ok("... F11 still works after the restart", package.loaded["ultimate_ui.sandbox.editor"].active() == true)
UI_TOOL.keypressed("f11", "f11", false)
-- F10 cannot turn off the sandbox status strip (alwaysSandbox = true)
UI_TOOL.keypressed("f10", "f10", false)
local drawnAfterF10 = {}
local origPrint = love.graphics.print
love.graphics.print = function(s, ...) drawnAfterF10[#drawnAfterF10 + 1] = tostring(s); return origPrint(s, ...) end
frame()
love.graphics.print = origPrint
print = realprint
ok("F10 does not hide the sandbox status strip", table.concat(drawnAfterF10, "\n"):find("SANDBOX", 1, true) ~= nil)
-- resizefreeze wraps love.draw in an outer snapshot canvas: overlay/editor must draw onto that canvas, not nil
do
  local snap = { _isSnap = true }
  local activeCanvas = snap
  local origGetCanvas, origSetCanvas = love.graphics.getCanvas, love.graphics.setCanvas
  love.graphics.getCanvas = function() return activeCanvas end
  love.graphics.setCanvas = function(c) activeCanvas = type(c) == "table" and c[1] or c end
  local drawnOnSnap = {}
  local origP = love.graphics.print
  love.graphics.print = function(s, ...) if activeCanvas == snap then drawnOnSnap[#drawnOnSnap + 1] = tostring(s) end return origP(s, ...) end
  print = noop
  UI_TOOL.keypressed("f11", "f11", false)
  frame()
  UI_TOOL.keypressed("f11", "f11", false)
  love.graphics.print = origP
  love.graphics.getCanvas, love.graphics.setCanvas = origGetCanvas, origSetCanvas
  print = realprint
  ok("overlay + editor draw onto outer snapshot canvas (not nil)", activeCanvas == snap and table.concat(drawnOnSnap, "\n"):find("SANDBOX", 1, true) ~= nil)
end
print = noop
UI_TOOL.leave()
print = realprint
ok("leaving the tool does not throw", true)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
