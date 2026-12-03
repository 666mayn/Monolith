-- tests/test_tool_installer.lua : tests for suite/tool_suite_template.lua,
-- suite/tool_grabber.lua, and suite/tools/tool_installer.lua.
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local ROOT = "/tmp/monolith_tool_installer_test"
os.execute(("rm -rf %s && mkdir -p %s/suite/tools %s/tools %s/save"):format(ROOT, ROOT, ROOT, ROOT))
local function put(rel, text) local f = assert(io.open(ROOT .. "/" .. rel, "wb")); f:write(text); f:close() end
local function slurp(rel) local f = io.open(ROOT .. "/" .. rel, "rb"); if not f then return nil end local s = f:read("*a"); f:close(); return s end

put("main.lua", 'local Shell = require("suite.shell")\nShell.register(require("suite.tools.code"))\nfunction love.load(args) Shell.load(args) end\n')
put("tools/profile_gc.lua", "-- built-in\n")
put("tools/sprite_packer.lua", "return { title = 'Sprite Packer', draw = function() end }\n")

local function isDir(p) local r = os.execute(("[ -d '%s' ]"):format(p)); return r == true or r == 0 end
local font = { getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = function() end }
love = {
  graphics = setmetatable({ newFont = function() return font end, getFont = function() return font end, getDimensions = function() return 1280, 720 end },
    { __index = function() return function() end end }),
  window = { setTitle = function() end, getFullscreen = function() return false end, setFullscreen = function() return true end },
  system = { getOS = function() return "Linux" end },
  keyboard = { isDown = function() return false end },
  mouse = { getPosition = function() return 0, 0 end },
  filesystem = {
    getSource = function() return ROOT end,
    getSaveDirectory = function() return ROOT .. "/save" end,
    isFused = function() return false end,
    getInfo = function(p)
      local full = ROOT .. "/" .. p
      if isDir(full) then return { type = "directory" } end
      local f = io.open(full, "rb"); if f then f:close(); return { type = "file", modtime = 1, size = 10 } end
    end,
    getDirectoryItems = function(p)
      local out, h = {}, io.popen(("ls -A1 '%s/%s' 2>/dev/null"):format(ROOT, p))
      if h then for line in h:lines() do out[#out + 1] = line end; h:close() end
      return out
    end,
    read = function(p) return slurp(p) end,
    write = function(p, s) put("save/" .. p, s); return true end,
  },
}

local Template = require("suite.tool_suite_template")
local ToolGrabber = require("suite.tool_grabber")
local ToolInstaller = require("suite.tools.tool_installer")
local Shell = require("suite.shell")

-- 1. Template.build wraps minimal tool & function
local suiteA = Template.build({ draw = function() end }, { id = "My Tool!", title = "My Tool", version = "1.2.0" })
eq("template: sanitizes id", suiteA.id, "my_tool")
eq("template: title", suiteA.title, "My Tool")
ok("template: status()", type(suiteA.status()) == "string" and suiteA.status():find("1.2.0", 1, true) ~= nil)
ok("template: draw() does not error", pcall(suiteA.draw, 0, 0, 400, 300))

local suiteFn = Template.build(function() error("boom") end, { id = "fn_tool", title = "Fn Tool" })
ok("template: draw() isolates inner errors", pcall(suiteFn.draw, 0, 0, 400, 300))

-- 2. ToolGrabber validation & reserved ID guard
local synOk, synErr = ToolGrabber.verifySource("return { invalid = ")
eq("grabber: rejects syntax error", synOk, false)
ok("grabber: syntax error message", tostring(synErr):find("syntax", 1, true) ~= nil)

local resOk, resErr = ToolGrabber.installTool(ROOT, { id = "code", title = "Fake Code" }, "return {}")
eq("grabber: refuses reserved core id", resOk, false)
ok("grabber: reserved id message", tostring(resErr):find("reserved", 1, true) ~= nil)

-- 3. Install curated tool & registerAll
local instOk, instEntry = ToolGrabber.installTool(ROOT, {
  id = "palette_gen", title = "Palette Gen", version = "0.2.0", author = "666mayn",
}, "return { draw = function() end }")
eq("grabber: installTool succeeds", instOk, true)
eq("grabber: manifest entry id", instEntry and instEntry.id, "palette_gen")
ok("grabber: manifest written", slurp("suite/installed_tools.lua"):find("palette_gen", 1, true) ~= nil)

local registered = {}
local mockShell = {
  tools = function() return {} end,
  register = function(t) registered[#registered + 1] = t end,
}
local prevPath = package.path
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. prevPath
local regCount = ToolGrabber.registerAll(mockShell, ROOT)
package.path = prevPath
eq("grabber: registerAll registers installed tool", regCount, 1)
eq("grabber: registered tool id", registered[1] and registered[1].id, "palette_gen")

-- 4. Static main.lua call wiring & unwiring
local wOk = ToolGrabber.wireMain(ROOT .. "/main.lua", "palette_gen", "suite.tools.installed.palette_gen")
eq("grabber: wireMain succeeds", wOk, true)
ok("grabber: main.lua contains Shell.register call", slurp("main.lua"):find('Shell.register(require("suite.tools.installed.palette_gen"))', 1, true) ~= nil)
local wOk2, msg2 = ToolGrabber.wireMain(ROOT .. "/main.lua", "palette_gen", "suite.tools.installed.palette_gen")
eq("grabber: wireMain is idempotent", wOk2, true)
eq("grabber: wireMain reports already wired", msg2, "already wired")
ToolGrabber.unwireMain(ROOT .. "/main.lua", "palette_gen")
eq("grabber: unwireMain removes call", slurp("main.lua"):find("palette_gen", 1, true), nil)

-- 5. Manual tool scan & ToolInstaller registry filtering (tested == true only)
local manual = ToolGrabber.scanManualTools(ROOT)
eq("grabber: scanManualTools skips profile_gc.lua and finds sprite_packer.lua", #manual, 1)
eq("grabber: manual id", manual[1] and manual[1].id, "sprite_packer")

-- 5. awesome-love2d & 666mayn parsers + [experimental] <-> [tested] tag toggling
local awesomeItems = ToolInstaller.parseAwesomeReadme([[
## Table of Contents
* [UI](#ui)
## UI
* [SUIT](https://github.com/vrld/SUIT) - Immediate mode GUI library for LOVE.
* [Slab](https://github.com/coding-jackalope/Slab) - Immediate mode GUI toolkit.
]])
eq("installer: parseAwesomeReadme count", #awesomeItems, 2)
eq("installer: awesome category", awesomeItems[1] and awesomeItems[1].category, "UI")
eq("installer: awesome defaultTag is experimental", awesomeItems[1] and awesomeItems[1].defaultTag, "experimental")
eq("installer: awesome description", awesomeItems[1] and awesomeItems[1].description, "Immediate mode GUI library for LOVE.")

local maynItems = ToolInstaller.parseGitHubReposJson([[
[
  {"name":"Monolith","html_url":"https://github.com/666mayn/Monolith","clone_url":"https://github.com/666mayn/Monolith.git","description":"Main suite"},
  {"name":"g3d-map-editor","html_url":"https://github.com/666mayn/g3d-map-editor","clone_url":"https://github.com/666mayn/g3d-map-editor.git","description":"Map editor"},
  {"name":"TileBrush","html_url":"https://github.com/666mayn/TileBrush","clone_url":"https://github.com/666mayn/TileBrush.git","description":"Backported tile brush"}
]
]])
eq("installer: parseGitHubReposJson keeps Monolith + builtins + others", #maynItems, 3)
eq("installer: Monolith flagged isMonolith", maynItems[1] and maynItems[1].isMonolith, true)
eq("installer: g3d-map-editor flagged isBuiltin", maynItems[2] and maynItems[2].isBuiltin, true)
eq("installer: builtin g3d-map-editor isInstalled", ToolInstaller.isInstalled(maynItems[2]), true)
eq("installer: TileBrush not installed", ToolInstaller.isInstalled(maynItems[3]), false)

local poppedOut = nil
ToolInstaller.load({ toast = function() end, back = function() end, popOut = function(id) poppedOut = id; return true end })
eq("installer: openUpdater pops out updater", ToolInstaller.openUpdater(), true)
eq("installer: openUpdater target id", poppedOut, "updater")
eq("installer: builtin refuses double-install", ToolInstaller.installRepoItem(maynItems[2]), false)

-- 6. Smart library extraction (groverburger/g3d style repo with extra demo/assets/tests)
local g3dStage = ROOT .. "/suite/tools/installed/_staging_g3d"
os.execute(("mkdir -p '%s/g3d' '%s/assets' '%s/tests'"):format(g3dStage, g3dStage, g3dStage))
put("suite/tools/installed/_staging_g3d/g3d/init.lua", "return { title = 'g3d', draw = function() end }\n")
put("suite/tools/installed/_staging_g3d/main.lua", "-- demo\n")
put("suite/tools/installed/_staging_g3d/conf.lua", "-- conf\n")
put("suite/tools/installed/_staging_g3d/assets/cube.obj", "v 0 0 0\n")
local info = ToolGrabber.inspectRepoContents(g3dStage, "g3d")
eq("grabber: inspectRepoContents auto-picks g3d dir", info.autoPath, "g3d")
eq("grabber: inspectRepoContents kind is dir", info.autoKind, "dir")
local extPrev = package.path
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. extPrev
local extOk = ToolGrabber.extractAndInstall(ROOT, { id = "g3d", title = "g3d", author = "groverburger" }, g3dStage, info.autoPath, info.autoKind)
package.path = extPrev
eq("grabber: extractAndInstall succeeds", extOk, true)
eq("grabber: staging dir cleaned up", isDir(g3dStage), false)
ok("grabber: extracted g3d/init.lua exists", slurp("suite/tools/installed/g3d_lib/init.lua") ~= nil)
eq("grabber: demo assets excluded", slurp("suite/tools/installed/g3d_lib/assets/cube.obj"), nil)

-- 7. Tag toggle & installFromRepo
eq("installer: effectiveTag starts experimental for awesome", ToolInstaller.effectiveTag(awesomeItems[1]), "experimental")
eq("installer: toggleTag flips to tested", ToolInstaller.toggleTag(awesomeItems[1]), "tested")
eq("installer: persisted tag override", ToolGrabber.loadTags(ROOT)["suit"], "tested")

local repoDir = ROOT .. "/suite/tools/installed/suit_repo"
os.execute(("mkdir -p '%s'"):format(repoDir))
put("suite/tools/installed/suit_repo/init.lua", "return { draw = function() end }\n")
local repoPrevPath = package.path
package.path = ROOT .. "/?.lua;" .. ROOT .. "/?/init.lua;" .. repoPrevPath
local repoOk = ToolGrabber.installFromRepo(ROOT, awesomeItems[1], repoDir)
package.path = repoPrevPath
eq("grabber: installFromRepo succeeds", repoOk, true)

ok("installer: draw() succeeds", pcall(ToolInstaller.draw, 0, 0, 860, 620))
eq("installer: persistent tab (not popoutOnly)", not ToolInstaller.popoutOnly, true)
Shell.register(ToolInstaller)

os.execute(("rm -rf %s"):format(ROOT))
print(("test_tool_installer: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
