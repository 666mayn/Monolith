-- tests/test_shell_popout.lua : suite/shell.lua's pop-out layer (ownership gating, unsaved-work reporting, refusals,
-- settings rows, tab/Alt+W/middle-click routing) against a mocked LOVE and the REAL bridge (suite/popout.lua, local sockets).
-- Nothing here starts a second process: only the paths that refuse, report or route are driven.
--   texlua tests/test_shell_popout.lua   (from the Monolith folder)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local files, keysDown, quitCalls = {}, {}, 0
local font = { getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = function() end }
love = {
  _version_major = 11,
  system = { getOS = function() return "Linux" end, getClipboardText = function() return "" end, setClipboardText = function() end },
  filesystem = {
    write = function(p, s) files[p] = s; return true end, read = function(p) return files[p] end,
    remove = function(p) files[p] = nil; return true end,
    getExecutablePath = function() return "/usr/bin/love" end, getSource = function() return "." end, isFused = function() return false end,
    getSaveDirectory = function() return "/tmp/monolith_shell_popout_save" end,
    getInfo = function() return nil end, getDirectoryItems = function() return {} end,
  },
  window = {
    setTitle = function() end, getPosition = function() return 0, 0, 1 end, getDisplayCount = function() return 1 end,
    getDesktopDimensions = function() return 1920, 1080 end, getFullscreen = function() return false end, isMinimized = function() return false end,
    setFullscreen = function() return true end, getMode = function() return 1280, 720, {} end,
  },
  graphics = {
    getDimensions = function() return 1280, 720 end, newFont = function() return font end, setFont = function() end,
    setColor = function() end, clear = function() end, rectangle = function() end, print = function() end, printf = function() end,
    setScissor = function() end, origin = function() end, setCanvas = function() end, setShader = function() end,
    setDepthMode = function() end, setBackgroundColor = function() end, setLineWidth = function() end, line = function() end,
    polygon = function() end, circle = function() end, getWidth = function() return 1280 end, getHeight = function() return 720 end,
  },
  keyboard = {
    isDown = function(...) for _, k in ipairs({ ... }) do if keysDown[k] then return true end end return false end,
    hasKeyRepeat = function() return false end, setKeyRepeat = function() end,
  },
  mouse = { getPosition = function() return 0, 0 end, setRelativeMode = function() end },
  event = { quit = function() quitCalls = quitCalls + 1 end },
  timer = { getTime = function() return os.clock() end },
}
arg = nil

local Shell = require("suite.shell")
local function tool(id, title, extra)
  local t = { id = id, title = title, draw = function() end, update = function() end,
    enter = function() end, leave = function() end }     -- the shell calls tool.enter(Shell): plain functions, no self
  for k, v in pairs(extra or {}) do t[k] = v end
  return t
end
local state = { codeDirty = false, mapDirty = false }
Shell.register(tool("code", "Code", { dirty = function() return state.codeDirty end, snapshot = function() return {} end, restore = function() end }))
Shell.register(tool("map",  "Map",  { dirty = function() return state.mapDirty end }))   -- NO snapshot(): cannot travel
Shell.register(tool("build", "Build"))
Shell.load({ "--windowed" })

-- ------------------------------------------------------------------ Shell.unsaved --
eq("nothing unsaved at start", #Shell.unsaved(), 0)
state.codeDirty = true
local u = Shell.unsaved()
eq("a dirty tool is listed", u[1], "Code"); eq("only that one", #u, 1)
eq("the asking tool is excluded", #Shell.unsaved("code"), 0)
state.mapDirty = true
eq("two dirty tools", #Shell.unsaved("build"), 2)
eq("... minus the caller", #Shell.unsaved("map"), 1)
state.codeDirty, state.mapDirty = false, false
eq("clean again", #Shell.unsaved(), 0)

-- ------------------------------------------------------------------ ownership --
for _, id in ipairs({ "code", "map", "build" }) do eq("docked tool is not windowed: " .. id, Shell.windowed(id), false) end
eq("unknown tool is not windowed", Shell.windowed("nope"), false)

-- ------------------------------------------------------------------ refusals (no process is started) --
local r, why = Shell.popOut("nope")
eq("popOut of an unknown tool is refused", r, false); ok("... with a reason", type(why) == "string" and #why > 0)
state.mapDirty = true
r, why = Shell.popOut("map")
eq("a tool with unsaved work and no snapshot() is refused", r, false)
ok("... naming the tool", why and why:find("Map", 1, true))
eq("... and it stays in the main window", Shell.windowed("map"), false)
state.mapDirty = false
eq("dock of a tool that is not away is refused", (Shell.dock("code")), false)
Shell.dockAll()   -- nothing is away: must not raise
ok("dockAll with nothing open is harmless", true)

-- ------------------------------------------------------------------ Alt+W routing --
do
  local toasts, oldToast = {}, Shell.toast
  Shell.toast = function(text, secs, kind) toasts[#toasts + 1] = { text = text, kind = kind } end
  Shell.switch("map"); state.mapDirty = true
  keysDown = { lalt = true }; Shell.keypressed("w", "w", false); keysDown = {}
  local last = toasts[#toasts]
  ok("Alt+W on a tool that cannot travel (unsaved, no snapshot) toasts an error", last and last.kind == "error")
  ok("... naming the tool", last and last.text:find("Map", 1, true))
  eq("... and the tool did not leave", Shell.windowed("map"), false)
  state.mapDirty = false
  Shell.toast = oldToast
end

-- ------------------------------------------------------------------ quit guard sees unsaved work --
do
  state.codeDirty = true
  eq("quit is held back while a tool has unsaved work", Shell.quit(), true)
  state.codeDirty = false
  eq("quit goes through when everything is saved", not Shell.quit(), true)
end

-- ------------------------------------------------------------------ settings rows --
Shell.openSettings()
ok("settings open", Shell.settingsOpen())
local labels = {}
for _, row in ipairs(Shell.settingsRows) do
  local lab = type(row.label) == "function" and row.label() or row.label
  if not (row.hidden and row.hidden()) then labels[#labels + 1] = lab end
end
local joined = table.concat(labels, "|")
ok("settings has a pop-out row", joined:lower():find("pop out", 1, true) or joined:lower():find("bring back", 1, true))
ok("settings has Dock all windows", joined:find("Dock all windows", 1, true))
ok("settings has Reopen windows on start", joined:find("Reopen windows on start", 1, true))
Shell.closeSettings()

-- ------------------------------------------------------------------ broadcast / listen are safe --
local got
local unlisten = Shell.listen("ping", function(d) got = d end)
Shell.broadcast("ping", { n = 1 })       -- only OTHER windows hear it: must not raise, must not echo back
eq("a window does not hear its own broadcast", got, nil)
ok("callTool on a docked tool with no remote method does not raise", pcall(Shell.callTool, "code", "open", "x"))

-- ------------------------------------------------------------------ a crashed tool keeps its unsaved flag (Patch-1) --
do
  local crash = false
  local t = Shell.tool("code")
  local realDirty = t.dirty
  t.dirty = function() if crash then error("boom") end return state.codeDirty end
  state.codeDirty = true
  eq("dirty tool is listed before it crashes", Shell.unsaved()[1], "Code")
  crash = true
  Shell.unsaved()                                   -- this call faults the tool
  ok("the tool is now marked faulted", t.fault ~= nil)
  eq("a crashed tool that held unsaved work is STILL reported", Shell.unsaved()[1], "Code")
  Shell.update(10)                                  -- let any quit-armed timer from earlier checks run out
  eq("... so quitting still warns", Shell.quit(), true)
  t.fault, crash, state.codeDirty, t.dirty = nil, false, false, realDirty
  Shell.update(10)                                  -- and again for the one just armed
  eq("a tool that never held unsaved work is not reported after a crash", #Shell.unsaved(), 0)
  ok("Shell.filedropped(nil) does not raise", pcall(Shell.filedropped, nil))
end

print(("shell pop-out: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
