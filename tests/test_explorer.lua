-- tests/test_explorer.lua : the Code tool's file explorer (suite/explorer.lua) + the exports/ access in suite/glue.lua,
-- against a mocked LOVE over a real temp folder.   texlua tests/test_explorer.lua   (from the Monolith folder; Linux/macOS)
package.path = "./?.lua;./?/init.lua;" .. package.path
local passed, failed = 0, 0
local function eq(n, got, want)
  if got == want then passed = passed + 1 else failed = failed + 1; print(("FAIL  %s\n   got:  %s\n   want: %s"):format(n, tostring(got), tostring(want))) end
end
local function ok(n, c) eq(n, not not c, true) end

local ROOT = "/tmp/monolith_explorer_test"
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
local font = { getWidth = function(_, s) return #s * 8 end, getHeight = function() return 13 end, setFilter = function() end }
love = {
  graphics = { newFont = function() return font end, setFont = function() end, setColor = function() end,
    rectangle = function() end, print = function() end, setScissor = function() end },
  system = { getOS = function() return "Linux" end },
  filesystem = {
    getSource = function() return ROOT end, getSaveDirectory = function() return ROOT .. "/save" end,
    getInfo = function(p)
      local full = ROOT .. "/" .. p
      local f = io.open(full, "rb")
      if f then local isd = f:read(0) == nil and isDir(full); f:close(); if isd then return { type = "directory" } end return { type = "file", modtime = 1, size = 1 } end
      if isDir(full) then return { type = "directory" } end
    end,
    read = function(p) local f = io.open(ROOT .. "/" .. p, "rb"); if not f then return nil, "no" end local s = f:read("a"); f:close(); return s end,
    getDirectoryItems = function(d)
      local out, h = {}, io.popen(("ls -1 '%s/%s' 2>/dev/null"):format(ROOT, d))
      for l in h:lines() do out[#out + 1] = l end h:close() return out
    end,
  },
}
local glue = require("suite.glue")
glue.setFontSize(16)
local Explorer = require("suite.explorer")

------------------------------------------------------------------- glue: exports --
local dirs, files = glue.listExports("")
eq("exports root: one folder (ui)", dirs[1], "ui"); eq("... and README.md", files[1], "README.md")
local _, uiFiles = glue.listExports("ui")
eq("exports/ui lists its files", #uiFiles, 2)
local d2 = glue.listExports("../my_projects"); eq("listExports refuses .. ", #d2, 0)
eq("read exports file (no project open needed)", glue.fs.read("exports:ui/main_menu.lua"), "return 1\n")
eq("exports path with .. is refused", (glue.fs.read("exports:../my_projects/demo/main.lua")), nil)
eq("missing export file", (glue.fs.read("exports:ui/nope.lua")), nil)
ok("write an exports file", glue.fs.write("exports:ui/main_menu.lua", "return 99\n"))
local f = io.open(ROOT .. "/ultimate_ui/exports/ui/main_menu.lua"); eq("... it landed next to main.lua", f:read("a"), "return 99\n"); f:close()
ok("write a NEW exports file in a new folder", glue.fs.write("exports:ui/sub/x.lua", "return 0\n"))
ok("mtime of an exports file", glue.fs.mtime("exports:ui/main_menu.lua") ~= nil)
eq("a project path is still refused with no project open", (glue.fs.read("main.lua")), nil)
eq("isTextFile lua", glue.isTextFile("a.lua"), true); eq("isTextFile png", glue.isTextFile("a.png"), false)
eq("exportPath", glue.exportPath("ui/a.lua"), "exports:ui/a.lua")

----------------------------------------------------------------------- explorer --
local opened, projects, notes, modified, active = {}, {}, {}, {}, nil
local T = setmetatable({}, { __index = function() return { 1, 1, 1, 1 } end })
local ex = Explorer.new{
  theme = T,
  onOpen = function(p) opened[#opened + 1] = p end,
  onOpenProject = function(n) projects[#projects + 1] = n; glue.setProject(n) end,
  onNote = function(t) notes[#notes + 1] = t end,
  isModified = function(p) return modified[p] end,
  activePath = function() return active end,
}
local drawn = {}
local d = { rect = function() end, text = function(s) drawn[#drawn + 1] = s end, clip = function() end, unclip = function() end }
local function frame() drawn = {}; ex:draw(d, 0, 20, 240, 400) end
local rowH = glue.host.lineHeight + 6
-- click the n-th row (1-based) at the current scroll
local function click(n, x) return ex:mousepressed(x or 40, 20 + rowH + (n - 1) * rowH + 2 - ex.scroll, 1) end

ex:refresh(); frame()
eq("no project: first row is MY_PROJECTS", ex.rows[1].label, "MY_PROJECTS")
local names = {}
for _, r in ipairs(ex.rows) do if r.kind == "project" then names[#names + 1] = r.name end end
eq("... lists the projects", table.concat(names, ","), "demo,other")
local last = ex.rows[#ex.rows]
local sec = {}
for _, r in ipairs(ex.rows) do if r.kind == "section" then sec[#sec + 1] = r.label end end
eq("exports section is always there", sec[2], "EXPORTS (UI EDITOR)")
ok("README.md visible in exports", (function() for _, r in ipairs(ex.rows) do if r.path == "exports:README.md" then return true end end end)())

ok("EXPLORER title drawn", drawn[1] == "EXPLORER")
click(2)                                         -- row 2 = project "demo"
eq("clicking a project opens it", projects[1], "demo")
frame()
eq("project open: section is its upper-cased name", ex.rows[1].label, "DEMO")
local kinds = {}
for i = 2, 5 do kinds[#kinds + 1] = ex.rows[i].kind .. ":" .. ex.rows[i].label end
eq("dirs first, then files; dotfiles hidden", table.concat(kinds, " "), "dir:assets dir:scripts file:main.lua section:EXPORTS (UI EDITOR)")
click(3)                                         -- fold? row 3 = dir scripts
frame()
eq("clicking a folder expands it", ex.rows[4].label, "player.lua")
click(5)                                         -- main.lua
eq("clicking a file opens it (project-relative path)", opened[1], "main.lua")
click(4)
eq("nested file opens with its folder", opened[2], "scripts/player.lua")
click(2)                                         -- assets
frame()
click(3)                                         -- icon.png
eq("a png is not opened", #opened, 2)
ok("... a note says so", notes[1] and notes[1]:find("not a text file"))
ex:refresh()
local xi; for i, r in ipairs(ex.rows) do if r.kind == "section" and r.key == "s:x" then xi = i end end
click(xi + 1)                                    -- dir ui in exports
frame()
local pi; for i, r in ipairs(ex.rows) do if r.path == "exports:ui/page_texts.lua" then pi = i end end
ok("exports folder expands", pi ~= nil)
click(pi)
eq("an export file opens as exports:<path>", opened[3], "exports:ui/page_texts.lua")

active, modified["main.lua"] = "main.lua", true
frame()
local star = false; for _, s in ipairs(drawn) do if s == "main.lua *" then star = true end end
ok("unsaved file shows a *", star)

click(1)                                         -- fold the project section
frame()
eq("clicking the header folds the section", ex.rows[2].kind, "section")
click(1)

-- scrolling and resizing
for i = 1, 60 do put("my_projects/demo/f" .. i .. ".lua", "x") end
ex:refresh(); frame()
ex:wheel(-5); ok("wheel scrolls down", ex.scroll > 0)
ex:wheel(1000); eq("wheel stops at the top", ex.scroll, 0)
ex:wheel(-1000); local maxs = ex.scroll; ex:wheel(-5); eq("... and at the bottom", ex.scroll, maxs)
eq("wheel inside the panel", ex:contains(10, 100), true); eq("outside it", ex:contains(500, 100), false)
ok("grabbing the right edge starts a drag", ex:mousepressed(240, 100, 1)); 
ok("dragging reports handled", ex:mousemoved(400, 100)); eq("width follows the mouse", ex.width, 400)
ex:mousemoved(5000, 100); eq("width is capped", ex.width, 640)
ex:mousemoved(0, 100); eq("... and has a floor", ex.width, 150)
ok("release ends the drag", ex:mousereleased())
eq("widthFor never takes more than 60% of a small window", ex:widthFor(200), 150)
ex.open = false
eq("a hidden explorer ignores clicks", ex:mousepressed(10, 40, 1), false)
eq("... and owns no area", ex:contains(10, 40), false)

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
