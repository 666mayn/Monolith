-- tests/test_module_contracts.lua : the contracts of the two extracted modules, suite/runner.lua and suite/tools/code/options.lua,
-- and that the facades in glue.lua / code.lua still delegate (v0.0.8 Patch 2 modularization).
-- Mocked LOVE over a real temp folder.   texlua tests/test_module_contracts.lua   (from the Monolith folder; Linux/macOS)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local ROOT = "/tmp/monolith_module_contracts_test"
os.execute(("rm -rf %s && mkdir -p %s/my_projects/game %s/save"):format(ROOT, ROOT, ROOT))
local function put(path, text) local f = assert(io.open(path, "wb")); f:write(text); f:close() end
local function slurp(path) local f = io.open(path, "rb"); if not f then return nil end local s = f:read("a"); f:close(); return s end
put(ROOT .. "/my_projects/game/main.lua", "print(1)\n")

local function isDir(p) local r = os.execute(("[ -d '%s' ]"):format(p)); return r == true or r == 0 end
local font = { getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = function() end }
love = {
  graphics = setmetatable({ newFont = function() return font end, getFont = function() return font end, getDimensions = function() return 1280, 720 end },
    { __index = function() return function() end end }),
  system = { getOS = function() return "Linux" end },
  timer = { getTime = function() return 0 end },
  keyboard = { isDown = function() return false end },
  filesystem = {
    getSource = function() return ROOT end, getSaveDirectory = function() return ROOT .. "/save" end,
    getInfo = function(p)
      if p:match("^ultimate_ui/fonts/") then return { type = "file", modtime = 1, size = 1 } end
      local full = (p:match("^monolith_code_options") and (ROOT .. "/save/") or (ROOT .. "/")) .. p
      if isDir(full) then return { type = "directory" } end
      local f = io.open(full, "rb"); if f then f:close(); return { type = "file", modtime = 1, size = 1 } end
    end,
    read = function(p) return slurp((p:match("^monolith_code_options") and (ROOT .. "/save/") or (ROOT .. "/")) .. p) end,
    write = function(p, s) put(ROOT .. "/save/" .. p, s); return true end,
    getDirectoryItems = function(d)
      local out, h = {}, io.popen(("ls -1 '%s/%s' 2>/dev/null"):format(ROOT, d))
      for l in h:lines() do out[#out + 1] = l end h:close() return out
    end,
  },
}

---------------------------------------------------------------------------------------------------- Runner
local Runner = require("suite.runner")
local glue = require("suite.glue")
ok("glue.loveExe is the runner's", glue.loveExe == Runner.loveExe)
local realArg = arg; arg = nil
eq("loveExe falls back to love", Runner.loveExe(), "love")
arg = { [-1] = "C:\\Games\\love.exe", [0] = "main.lua" }
eq("loveExe uses the lowest arg index", Runner.loveExe(), "C:/Games/love.exe")
arg = realArg

-- readLog: advances the offset, restarts when the log shrinks, marks the exit line and drops the pid file
put(ROOT .. "/job.log", "hello\n"); put(ROOT .. "/job.pid", "4242\n")
local job = { log = ROOT .. "/job.log", pid = ROOT .. "/job.pid", offset = 0 }
eq("readLog first chunk", Runner.readLog(job), "hello\n")
eq("readLog nothing new", Runner.readLog(job), "")
put(ROOT .. "/job.log", "x"); eq("readLog restarts after truncation", Runner.readLog(job), "x")
put(ROOT .. "/job.log", "x[monolith] game exited (code 0)\n")
Runner.readLog(job)
ok("exit line marks the job exited", job.exited)
eq("exit line removes the pid file", slurp(ROOT .. "/job.pid"), nil)
eq("stop never signals an exited job", Runner.stop(job, function() return false end), false)
eq("stop refuses junk", Runner.stop("junk", function() return false end), false)
eq("readLog on junk", Runner.readLog(nil), "")

-- start: the launcher script is written, the log is created, a job comes back (love itself is not installed here)
local env = { isWindows = function() return false end, shellQuote = function(s) return "'" .. s .. "'" end,
              saveReal = function(n) return ROOT .. "/save/" .. n end }
local j, err = Runner.start(ROOT .. "/my_projects/game", env)
ok("start returns a job", j and j.log and j.pid and j.offset == 0)
ok("start wrote run.sh", (slurp(ROOT .. "/save/run.sh") or ""):find("game exited", 1, true))
ok("start created the log", slurp(ROOT .. "/save/run.log") ~= nil)
local j2, err2 = Runner.start(ROOT .. "/x", { isWindows = env.isWindows, shellQuote = env.shellQuote, saveReal = function() return nil end })
eq("start without a save folder fails with a message", j2, nil); ok("   message given", type(err2) == "string")

-- the facade still validates BEFORE delegating
eq("startGame refuses a non-project", select(1, glue.startGame("/etc")), nil)
glue.setProject("game")
ok("startGame accepts the open project", glue.startGame(glue.projectRoot()) ~= nil)
os.remove(ROOT .. "/my_projects/game/main.lua")
local _, why = glue.startGame(glue.projectRoot())
ok("startGame refuses a project without main.lua", tostring(why):find("main.lua", 1, true))

---------------------------------------------------------------------------------------------------- Options
local Options = require("suite.tools.code.options")
local View = require("code").View
local C = { line = { 0, 0, 0, 1 } }
local toasts, relays, bcast = {}, 0, 0
local theShell = { toast = function(t) toasts[#toasts + 1] = t end, broadcast = function() bcast = bcast + 1 end, prompt = function() end }
local o = Options.new{ palette = C, shell = function() return theShell end, relayout = function() relays = relays + 1 end }
for _, k in ipairs{ "load", "save", "look", "codeItems", "themeItems", "mapThemeItems", "fontSizeItems", "hintItems", "waveItems",
                    "vsyncItems", "frameLimitItems", "fontItems" } do ok("contract: o." .. k, type(o[k]) == "function") end

o.load()
eq("default theme", o.look().theme, "onyx")
ok("load filled the palette", C.bg ~= nil)
local rows = o.themeItems()
ok("theme rows exist", #rows >= 6)
local midnight; for _, r in ipairs(rows) do if r.label:lower():find("midnight") then midnight = r end end
midnight.run()
eq("theme switch is recorded", o.look().theme, "midnight")
ok("theme switch recolors the shared palette (Midnight bg)", math.abs(View.theme.bg[3] - 0.13) < 0.01)
ok("save wrote the options file", (slurp(ROOT .. "/save/monolith_code_options.txt") or ""):find("theme=midnight", 1, true))
ok("save told the other windows", bcast >= 1)
-- a code color: set, written, reset
local tok = o.codeItems()[2]
ok("code color rows have a flyout", type(tok.sub) == "function")
tok.sub()[1].run()
ok("code color is saved", (slurp(ROOT .. "/save/monolith_code_options.txt") or ""):find("color.keyword=#", 1, true))
-- reload picks the file up again (another window changed it)
put(ROOT .. "/save/monolith_code_options.txt", "theme=graphite\nmaptheme=plum\nwaves=off\n")
o.load(true)
eq("reload reads the theme", o.look().theme, "graphite")
eq("reload reads the map theme", o.look().mapTheme, "plum")
-- garbage in the file falls back, never throws
put(ROOT .. "/save/monolith_code_options.txt", "theme=nonsense\ncolor.text=zzz\nfontsize=abc\n\0\255\n")
ok("a damaged options file loads", pcall(o.load))
ok("   and keeps a valid theme", o.look().theme ~= nil)
-- font size change asks for a relayout through env, not a global
local n0 = relays
o.fontSizeItems()[1].run()
ok("font size change calls env.relayout", relays > n0)
-- the shell may not exist yet (before Code.load): nothing throws
local early = Options.new{ palette = {}, shell = function() return nil end, relayout = function() end }
ok("save before the shell exists is safe", pcall(early.save))

print(("module contracts: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
