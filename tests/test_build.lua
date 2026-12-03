-- tests/test_build.lua : Focus items 1-3 -- the shared project context (suite/project.lua), the UI editor's dual-write
-- export (project + ultimate_ui/exports/ backup), and the .love packer (suite/zip.lua, suite/build.lua, the Build tool).
-- Mocked LOVE over a real temp folder.   texlua tests/test_build.lua   (from the Monolith folder; Linux/macOS)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local ROOT = "/tmp/monolith_build_test"
os.execute(("rm -rf %s && mkdir -p %s/my_projects/game/assets %s/my_projects/game/scripts %s/my_projects/game/maps %s/my_projects/game/ultimate_ui/ui %s/my_projects/game/ultimate_ui/sandbox %s/my_projects/game/ultimate_ui/exports %s/my_projects/game/tests %s/my_projects/game/.git %s/my_projects/game/build %s/my_projects/empty %s/maps %s/levels %s/save %s/suite"):format(ROOT, ROOT, ROOT, ROOT, ROOT, ROOT, ROOT, ROOT, ROOT, ROOT, ROOT, ROOT, ROOT, ROOT, ROOT))
os.execute("mkdir -p " .. ROOT .. "/my_projects/game/ultimate_ui/exports/ultimate_ui/ui " .. ROOT .. "/my_projects/empty/suite")
local function put(rel, text) local f = assert(io.open(ROOT .. "/" .. rel, "wb")); f:write(text); f:close() end
local function slurp(path) local f = io.open(path, "rb"); if not f then return nil end local s = f:read("a"); f:close(); return s end
local G = "my_projects/game/"
put(G .. "main.lua", "function love.load() end\n")
put(G .. "conf.lua", 'function love.conf(t) t.window.title = "Demo Game"; t.window.width = 960; t.window.height = 540; t.version = "11.5"; t.identity = "demo" end\n')
put(G .. "scripts/player.lua", "return {}\n")
put(G .. "assets/hero.png", "\137PNG\0\1\2")
put(G .. "assets/song.ogg", "OggS")
put(G .. "assets/notes.psd", "psd")
put(G .. "assets/data.json", "{}")
put(G .. "maps/level1.lua", "return {}\n")
put(G .. "ultimate_ui/init.lua", "return {}\n")
put(G .. "ultimate_ui/ui/main_menu.lua", "return {}\n")
put(G .. "ultimate_ui/sandbox/init.lua", "return {}\n")
put(G .. "ultimate_ui/exports/ultimate_ui/ui/main_menu.lua", "return {}\n")
put(G .. "tests/test_a.lua", "return {}\n")
put(G .. ".git/config", "x")
put(G .. "build/old.love", "x")
put(G .. "README.md", "# readme\n")
put(G .. "devnotes.txt", "notes\n")
put(G .. "LICENSE", "MIT\n")
put(G .. "scripts/FONT_LICENSE.txt", "ofl\n")
put("maps/demo.lua", "return {}\n")
put("conf.lua", 'function love.conf(t) t.window.title = "Monolith" end\n')
put("suite/shell.lua", "-- the shell\n")

local function isDir(p) local r = os.execute(("[ -d '%s' ]"):format(p)); return r == true or r == 0 end
local font = { getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = function() end,
               getAscent = function() return 12 end, getBaseline = function() return 12 end, getDescent = function() return 4 end }
local gstub = setmetatable({ newFont = function() return font end, getFont = function() return font end,
  getWidth = function() return 1920 end, getHeight = function() return 1080 end,
  getDimensions = function() return 1280, 720 end },
  { __index = function() return function() end end })
local clip
love = {
  graphics = gstub,
  system = { getOS = function() return "Linux" end, setClipboardText = function(t) clip = t end, getClipboardText = function() return clip or "" end },
  timer = { getTime = function() return 100 end },
  keyboard = { isDown = function() return false end, hasKeyRepeat = function() return false end, setKeyRepeat = function() end },
  mouse = { isDown = function() return false end, getPosition = function() return 0, 0 end },
  filesystem = {
    getSource = function() return ROOT end, getSaveDirectory = function() return ROOT .. "/save" end,
    getInfo = function(p)
      local full = ROOT .. "/" .. p
      local f = io.open(full, "rb")
      if f then local isd = f:read(0) == nil and isDir(full); local size = f:seek("end"); f:close(); if isd then return { type = "directory" } end return { type = "file", modtime = 1, size = size } end
      if isDir(full) then return { type = "directory" } end
    end,
    read = function(p) local f = io.open(ROOT .. "/" .. p, "rb"); if not f then local g = io.open(ROOT .. "/save/" .. p, "rb"); if not g then return nil, "no" end local s = g:read("a"); g:close(); return s end local s = f:read("a"); f:close(); return s end,
    write = function(p, d) local f = io.open(ROOT .. "/save/" .. p, "wb"); if not f then return false end f:write(d); f:close(); return true end,
    createDirectory = function() return true end,
    getDirectoryItems = function(d)
      local out, h = {}, io.popen(("ls -1 '%s/%s' 2>/dev/null"):format(ROOT, d))
      for l in h:lines() do out[#out + 1] = l end h:close() return out
    end,
  },
}
utf8 = utf8 or require("tests.utf8_shim")   -- stock luajit has no utf8; LOVE (and Lua 5.3+) do
package.loaded.utf8 = package.loaded.utf8 or utf8                      -- so a code-under-test `require("utf8")` finds it too
local glue = require("suite.glue")
glue.setFontSize(16)
local Zip = require("suite.zip")
local Build = require("suite.build")
local Project = require("suite.project")

---------------------------------------------------------------------------- zip --
eq("crc32 of the standard check string", string.format("%08x", Zip.crc32("123456789")), "cbf43926")
eq("crc32 of empty", Zip.crc32(""), 0)
local big = {}; for i = 0, 255 do big[#big + 1] = string.char(i) end; big = table.concat(big):rep(40)
local z = assert(Zip.build({ { name = "main.lua", data = "print(1)\n" }, { name = "a/b.bin", data = big }, { name = "e.txt", data = "" } }, { time = 1700000000 }))
local list = assert(Zip.read(z))
eq("zip: 3 entries", #list, 3); eq("zip: first is main.lua", list[1].name, "main.lua"); eq("zip: size kept", list[2].size, #big)
eq("zip: extract", Zip.extract(z, "main.lua"), "print(1)\n")
eq("zip: extract binary round trip", Zip.extract(z, "a/b.bin"), big)
local at = z:find("print(1)", 1, true)
local bad = z:sub(1, at) .. "X" .. z:sub(at + 2)
eq("zip: a flipped data byte is caught by the CRC", (Zip.read(bad)), nil)
eq("zip: garbage is not a zip", (Zip.read("hello")), nil)
eq("zip: refuses a name that climbs out", (Zip.build({ { name = "../x.lua", data = "" } })), nil)
eq("zip: refuses an absolute name", (Zip.build({ { name = "/x.lua", data = "" } })), nil)
eq("zip: refuses duplicates", (Zip.build({ { name = "a", data = "" }, { name = "a", data = "" } })), nil)
local zf = ROOT .. "/save/t.love"; local fh = io.open(zf, "wb"); fh:write(z); fh:close()
local r = os.execute("unzip -tq '" .. zf .. "' >/dev/null 2>&1")
ok("zip: the real unzip accepts the archive", r == true or r == 0)

---------------------------------------------------------------------- classify --
local function cls(p) local a, b = Build.classify(p); return tostring(a) end
eq("main.lua packs", cls("main.lua"), "true")
eq("code packs", cls("scripts/player.lua"), "true")
eq("png in a folder packs", cls("assets/hero.png"), "true")
eq("json in a folder packs", cls("assets/data.json"), "true")
eq("psd never", cls("assets/notes.psd"), "false")
eq("README.md never", cls("README.md"), "false")
eq("root-level txt is left out (not a folder)", cls("devnotes.txt"), "false")
eq("LICENSE packs", cls("LICENSE"), "true")
eq("font licence in a folder packs", cls("fonts/FONT_LICENSE.txt"), "true")
eq("sandbox is dev-only", cls("ultimate_ui/sandbox/editor.lua"), "false")
eq("ui exports backup is dev-only", cls("ultimate_ui/exports/ultimate_ui/ui/x.lua"), "false")
eq("tests are dev-only", cls("tests/test_a.lua"), "false")
eq("ai_tests are dev-only", cls("ai_tests/ai_error_tester.lua"), "false")
eq("ai audit reports are dev-only", cls("scripts/player-Audit.txt"), "false")
eq("hidden files never", cls("scripts/.DS_Store"), "false")
eq("a runtime ui module packs", cls("ultimate_ui/ui/main_menu.lua"), "true")
eq("zip files never", cls("assets/backup.zip"), "false")

----------------------------------------------------------------- project context --
local P = Project.get()
eq("no project: loaded=false", P.loaded, false); eq("no project: sandbox", P.sandbox, true)
eq("no project: name", P.name, "[no project]")
eq("no project: falls back to Monolith's folder", P.root_path, ROOT)
eq("no project: maps_dir", P.maps_dir, ROOT .. "/maps")
eq("no project: backup dir is ultimate_ui/exports", P.backup_dir, ROOT .. "/ultimate_ui/exports")
eq("no project: conf is Monolith's", P.config.title, "Monolith")
eq("sandbox read of maps/", Project.read("maps/demo.lua"), "return {}\n")
ok("sandbox write of maps/", Project.write("maps/new.lua", "return 1\n"))
eq("... landed in Monolith's maps/", slurp(ROOT .. "/maps/new.lua"), "return 1\n")
ok("sandbox write of levels/", Project.write("levels/new.lua", "return 2\n"))
local refused = Project.write("suite/shell.lua", "pwned")
eq("sandbox never writes code folders", refused, nil)
eq("... file untouched", slurp(ROOT .. "/suite/shell.lua"), "-- the shell\n")
eq("sandbox refuses ../", (Project.write("maps/../conf.lua", "x")), nil)
local dd, ff = Project.list("maps"); local names = {}
for _, n in ipairs(ff) do names[#names + 1] = n end; table.sort(names)
eq("sandbox list maps/", table.concat(names, ","), "demo.lua,new.lua")
eq("sandbox list refuses non-data folders", #select(2, Project.list("suite")), 0)
eq("no project: UI export has no project to write to", (Project.writeUiExport("ultimate_ui/ui/main_menu.lua", "x")), nil)

ok("open project", glue.setProject("game"))
P = Project.get()
eq("project: loaded", P.loaded, true); eq("project: name", P.name, "game")
eq("project: root_path", P.root_path, ROOT .. "/my_projects/game")
eq("project: maps_dir", P.maps_dir, ROOT .. "/my_projects/game/maps")
eq("project: levels_dir", P.levels_dir, ROOT .. "/my_projects/game/levels")
eq("project: ui_dir", P.ui_dir, ROOT .. "/my_projects/game/ultimate_ui/ui")
eq("project: assets_dir", P.assets_dir, ROOT .. "/my_projects/game/assets")
eq("project: conf title", P.config.title, "Demo Game"); eq("project: conf width", P.config.width, 960)
eq("project: conf version", P.config.version, "11.5"); eq("project: conf identity", P.config.identity, "demo")
eq("project: read goes to the project", Project.read("maps/level1.lua"), "return {}\n")
ok("project: write goes to the project", Project.write("maps/new.lua", "return 9\n"))
eq("... in the project, not in Monolith's maps/", slurp(ROOT .. "/my_projects/game/maps/new.lua"), "return 9\n")
eq("... Monolith's own maps/new.lua untouched", slurp(ROOT .. "/maps/new.lua"), "return 1\n")
local c = Project.parseConf("function love.conf(t) error('boom') end")
eq("parseConf: a broken conf is reported, not thrown", c, nil)
eq("parseConf: conf can not reach io (it errors like in LOVE's bare env)", (Project.parseConf("function love.conf(t) io.open('x') end")), nil)
glue.setProject(nil)
P = Project.get(); eq("closing the project goes back to the fallback", P.loaded, false)
glue.setProject("empty")
eq("a project without conf.lua: defaults + missing", Project.get().config.missing, true)
glue.setProject("game")

------------------------------------------------------- UI export: dual write ----
package.preload["ultimate_ui.fonts"]=function() return {new=function() return font end,get=function() return font end,textY=function() return 0 end,uniform=function() return false end,setUniform=function() end,list=function() return {} end,names=function() return {} end} end
package.preload["ultimate_ui.src.fonts"]=package.preload["ultimate_ui.fonts"]
package.preload["ultimate_ui.menu_input"]=function() return {getCurrentScreenName=function() return nil end} end
package.preload["ultimate_ui.src.menu_input"]=package.preload["ultimate_ui.menu_input"]
package.preload["ultimate_ui.ui_state"]=function() return {getState=function() return {pulseTime=0} end} end
package.preload["ultimate_ui.src.ui_state"]=package.preload["ultimate_ui.ui_state"]
package.preload["ultimate_ui.ui.background"]=function() return {shared=function() end,list=function() return {} end,setShared=function() end,draw=function() end} end
local eok, editor = pcall(require, "ultimate_ui.sandbox.editor")
if not eok then print("LOAD FAIL editor", editor); os.exit(1) end
local rel = "ultimate_ui/ui/main_menu.lua"
-- standalone: no target set -> only exports/ (unchanged behaviour of the template)
eq("editor default export folder", editor.exportDir(), "exports")
local shown = editor.writeExport(rel, "return 'standalone'\n")
ok("standalone export wrote exports/", shown ~= nil)
eq("... at <root>/exports/<file>", slurp(ROOT .. "/exports/" .. rel), "return 'standalone'\n")
-- embedded in Monolith: project + backup
editor.setExportTarget{ dir = glue.EXPORTS, mirror = function(r, t) return Project.writeUiExport(r, t) end }
eq("editor export folder is ultimate_ui/exports", editor.exportDir(), "ultimate_ui/exports")
shown = editor.writeExport(rel, "return 'v2'\n")
ok("dual export returned a path", shown ~= nil)
eq("dual: file is in the PROJECT (zero copy)", slurp(ROOT .. "/my_projects/game/" .. rel), "return 'v2'\n")
eq("dual: backup copy is in ultimate_ui/exports/", slurp(ROOT .. "/ultimate_ui/exports/" .. rel), "return 'v2'\n")
eq("dual: nothing new in the old exports/ place", slurp(ROOT .. "/exports/" .. rel), "return 'standalone'\n")
-- the explorer's exports section sees the backup
local dirs = glue.listExports("")
eq("explorer lists ultimate_ui/exports/", dirs[1], "ultimate_ui")
eq("explorer can read a backup file", glue.fs.read("exports:" .. rel), "return 'v2'\n")
-- the file written into the project is visible to the Code explorer's project tree right away
local pd = glue.listFolder("ultimate_ui/ui"); local pf = select(2, glue.listFolder("ultimate_ui/ui"))
eq("project tree shows the exported file", pf[1], "main_menu.lua")
-- no project open: backup only, no error
glue.setProject(nil)
eq("no project: export still writes the backup", editor.writeExport("ultimate_ui/ui/pause_menu.lua", "return 'p'\n") ~= nil, true)
eq("... backup exists", slurp(ROOT .. "/ultimate_ui/exports/ultimate_ui/ui/pause_menu.lua"), "return 'p'\n")
eq("... and nothing leaked into any project", slurp(ROOT .. "/my_projects/game/ultimate_ui/ui/pause_menu.lua"), nil)
-- a mirror that fails must not lose the backup
editor.setExportTarget{ dir = glue.EXPORTS, mirror = function() return nil, "disk full" end }
local sh2 = editor.writeExport("ultimate_ui/ui/hud.lua", "return 'h'\n")
ok("failing mirror: backup still written", sh2 ~= nil and slurp(ROOT .. "/ultimate_ui/exports/ultimate_ui/ui/hud.lua") == "return 'h'\n")
editor.setExportTarget{ dir = glue.EXPORTS, mirror = function() error("explode") end }
sh2 = editor.writeExport("ultimate_ui/ui/hud2.lua", "return 'h2'\n")
ok("throwing mirror: backup still written", sh2 ~= nil)
editor.setExportTarget{}   -- back to standalone
glue.setProject("game")

------------------------------------------------------------------------ build --
local fs = { list = function(r) return glue.listFolder(r) end, size = glue.projectFileSize, read = glue.readProjectBytes }
local scan = Build.collect(fs)
local inc = {}
for _, f in ipairs(scan.files) do inc[f.path] = true end
local function has(p) return inc[p] == true end
eq("scan: no errors", #scan.errors, 0)
eq("scan: main.lua is first", scan.files[1].path, "main.lua"); eq("scan: conf.lua second", scan.files[2].path, "conf.lua")
ok("packs code", has("scripts/player.lua")); ok("packs png", has("assets/hero.png")); ok("packs ogg", has("assets/song.ogg"))
ok("packs data", has("assets/data.json")); ok("packs exported map", has("maps/level1.lua"))
ok("packs the template's runtime modules", has("ultimate_ui/init.lua") and has("ultimate_ui/ui/main_menu.lua"))
ok("packs licences", has("LICENSE") and has("scripts/FONT_LICENSE.txt"))
ok("leaves out the sandbox", not has("ultimate_ui/sandbox/init.lua"))
ok("leaves out the exports backup", not has("ultimate_ui/exports/ultimate_ui/ui/main_menu.lua"))
ok("leaves out tests/.git/build/README/psd/notes", not (has("tests/test_a.lua") or has(".git/config") or has("build/old.love") or has("README.md") or has("assets/notes.psd") or has("devnotes.txt")))
local why = {}
for _, e in ipairs(scan.excluded) do why[e.path] = e.reason end
ok("excluded entries say why", why["README.md"] ~= nil and why["assets/notes.psd"] ~= nil and why["tests/"] ~= nil)
eq("sandbox folder is skipped as a whole", why["ultimate_ui/sandbox/"], "UI editor sandbox (dev tool)")

local out = ROOT .. "/out/game/Game.love"
local res, err = Build.run{ fs = fs, outPath = out, write = glue.writeReal, time = 1700000000 }
ok("build ok: " .. tostring(err), res ~= nil)
eq("build: file count", res.files, #scan.files)
local bytes = slurp(out)
ok("build: the .love was written (folders created)", bytes ~= nil and #bytes == res.bytes)
local zl = assert(Zip.read(bytes))
eq("build: main.lua at the archive root", zl[1].name, "main.lua")
local names2 = {}
for _, e in ipairs(zl) do names2[e.name] = true end
ok("build: archive has no editor files", not (names2["ultimate_ui/sandbox/init.lua"] or names2["README.md"] or names2["tests/test_a.lua"]))
eq("build: binary asset is byte-identical", Zip.extract(bytes, "assets/hero.png"), "\137PNG\0\1\2")
local r2 = os.execute("unzip -tq '" .. out .. "' >/dev/null 2>&1"); ok("build: unzip -t accepts it", r2 == true or r2 == 0)
local r3 = Build.run{ fs = fs, outPath = out, write = glue.writeReal, time = 1700000000 }
eq("build: reproducible with a fixed time", slurp(out), bytes)

put(G .. "scripts/bad.lua", "this is not lua (\n")
local res2 = Build.run{ fs = fs, outPath = out, write = glue.writeReal }
ok("a syntax error in a module is a warning, not a stop", res2 ~= nil)
local w = false; for _, m in ipairs(res2 and res2.warnings or {}) do if m:find("bad.lua", 1, true) then w = true end end
ok("... and it is named", w)
os.remove(ROOT .. "/my_projects/game/scripts/bad.lua")
put(G .. "main.lua", "this is not lua (\n")
local res3, err3 = Build.run{ fs = fs, outPath = ROOT .. "/out/never.love", write = glue.writeReal }
eq("a syntax error in main.lua stops the build", res3, nil); ok("... with the reason", tostring(err3):find("main.lua", 1, true))
eq("... and no file was left behind", slurp(ROOT .. "/out/never.love"), nil)
put(G .. "main.lua", 'local s = require("suite.shell")\nfunction love.load() end\n')
local res4 = Build.run{ fs = fs, outPath = out, write = glue.writeReal }
local dev = false; for _, m in ipairs(res4 and res4.warnings or {}) do if m:find("suite/", 1, true) then dev = true end end
ok("a main.lua that requires Monolith's suite/ is flagged", dev)
put(G .. "main.lua", "function love.load() end\n")

glue.setProject("empty")
local es = Build.collect(fs)
ok("a project with no main.lua is an error", #es.errors > 0 and es.errors[1]:find("main.lua", 1, true))
local e2, e2err = Build.run{ fs = fs, outPath = ROOT .. "/out/e.love", write = glue.writeReal }
eq("... and does not build", e2, nil)
put("my_projects/empty/main.lua", "x = 1\n"); put("my_projects/empty/suite/shell.lua", "-- monolith\n")
local ms = Build.collect(fs)
local monolith = false; for _, m in ipairs(ms.errors) do if m:find("Monolith itself", 1, true) then monolith = true end end
ok("a folder that IS Monolith is refused", monolith)
glue.setProject("game")

eq("fileName tidy", Build.fileName("My Game!"), "My_Game.love")
eq("sizeText", Build.sizeText(1536), "1.5 KB")

-------------------------------------------------------------------- Build tool --
local toasts, prompts = {}, {}
local shell = { toast = function(t, s, k) toasts[#toasts + 1] = { t, k } end, prompt = function(o) prompts[#prompts + 1] = o end,
  theme = setmetatable({}, { __index = function() return { 1, 1, 1, 1 } end }),
  tools = function() return { } end, tool = function() return nil end }
-- Shell.unsaved mirrors the real one (suite/shell.lua): titles of tools, other than exceptId, whose blocksSwitch() is true
shell.unsaved = function(exceptId)
  local out = {}
  for _, t in ipairs(shell.tools()) do
    if t.id ~= exceptId and t.blocksSwitch and t.blocksSwitch() then out[#out + 1] = t.title end
  end
  return out
end
local BT = require("suite.tools.build")
BT.load(shell)
local drawn = {}
local d = { rect = function() end, frame = function() end, clip = function() end, unclip = function() end, text = function(s) drawn[#drawn + 1] = s end, line = function() end }
glue.draw.text, glue.draw.rect, glue.draw.frame, glue.draw.clip, glue.draw.unclip = d.text, d.rect, d.frame, d.clip, d.unclip
BT.enter()
BT.draw(0, 20, 1280, 600)
local all = table.concat(drawn, "\n")
ok("tool draws the project", all:find("Demo Game", 1, true) and all:find("960x540", 1, true))
ok("tool shows the output path", all:find("build/game/game.love", 1, true))
ok("tool lists what is packed and what is left out", all:find("PACKED", 1, true) and all:find("LEFT OUT", 1, true))
eq("status line", BT.status(), "Build: game  >  " .. ROOT .. "/build/game/game.love")
BT.keypressed("b", nil, false, {})
eq("pressing B builds", toasts[#toasts][2], "ok")
ok("... into <Monolith>/build/<project>/", slurp(ROOT .. "/build/game/game.love") ~= nil)
-- unsaved work is refused
shell.tools = function() return { { title = "Code", blocksSwitch = function() return true end } } end
os.remove(ROOT .. "/build/game/game.love")
BT.keypressed("b", nil, false, {})
eq("unsaved work refuses the build", toasts[#toasts][2], "error")
eq("... and writes nothing", slurp(ROOT .. "/build/game/game.love"), nil)
shell.tools = function() return {} end
-- output folder prompt
BT.keypressed("o", nil, false, {})
eq("O opens the output prompt", #prompts, 1)
eq("... a relative path is refused", prompts[1].onSubmit("relative/dir"), "keep")
eq("... a folder inside Monolith's own code is refused", prompts[1].onSubmit(ROOT .. "/suite"), "keep")
eq("... a path with .. is refused", prompts[1].onSubmit(ROOT .. "/build/../suite"), "keep")
local OUT = "/tmp/monolith_build_test_elsewhere"
os.remove(OUT .. "/game.love")
prompts[1].onSubmit(OUT)
BT.keypressed("b", nil, false, {})
ok("a chosen output folder is used", slurp(OUT .. "/game.love") ~= nil)
ok("... and remembered in the save folder", (slurp(ROOT .. "/save/monolith_build.txt") or ""):find("game\t" .. OUT, 1, true))
BT.keypressed("c", nil, false, {})
eq("C copies the output path", clip, OUT .. "/game.love")
glue.setProject(nil); BT.projectChanged(); drawn = {}; BT.draw(0, 20, 1280, 600)
ok("no project: tool says so instead of crashing", table.concat(drawn, "\n"):find("No project open", 1, true))
BT.keypressed("b", nil, false, {}); eq("no project: build is refused", toasts[#toasts][2], "error")

------------------------------------------------------------- Map tool on Project --
glue.setProject(nil)
local MapTool = require("suite.tools.map")
local mshell = { toast = function() end, prompt = function() end, promptOpen = function() return false end, contentRect = function() return 0, 20, 1280, 600 end }
MapTool.load(mshell)
local mok, merr = pcall(MapTool.enter)
ok("map tool starts with NO project (sandbox fallback): " .. tostring(merr), mok)
eq("... on a blank map (no auto-open of Monolith's demo maps)", MapTool.status():find("demo", 1, true), nil)
local demo = assert(io.open("maps/demo.lua", "rb")); put(G .. "maps/level1.lua", demo:read("a")); demo:close()
glue.setProject("game")
MapTool.projectChanged()
mok, merr = pcall(MapTool.draw, 0, 20, 1280, 600)
ok("map tool draws after a project switch: " .. tostring(merr), mok)
eq("... and opened the project first map", (MapTool.status():find("level1", 1, true)) ~= nil, true)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
