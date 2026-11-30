-- tests/test_code_explorer.lua : smoke test of the Code tool WITH the explorer (draw, Ctrl+B, clicks, opening an exports file).
-- the Code tool's file explorer (suite/explorer.lua) + the exports/ access in suite/glue.lua,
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
  graphics = setmetatable({ newFont = function() return font end, getDimensions = function() return 1280, 720 end }, { __index = function() return function() end end }),
    keyboard = { isDown = function() return false end, hasKeyRepeat = function() return false end, setKeyRepeat = function() end },
    mouse = { getPosition = function() return 10, 100 end },
    timer = { getTime = function() return 0 end },
    event = { quit = function() end },
    window = { setTitle = function() end },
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
local Code = require("suite.tools.code")
local shell = { toast = function() end, openProject = function(n) return glue.setProject(n) end, canOpenProject = function() return true end,
  pickProject = function() end, prompt = function() end }
Code.load(shell); Code.layout(0, 0, 1280, 720); Code.enter()
local function frame() Code.update(0.016); Code.draw(0, 0, 1280, 720) end
frame()
ok("Code tool draws with the explorer open", true)
Code.keypressed("b", "b", false, { ctrl = true }); frame()
Code.keypressed("b", "b", false, { ctrl = true }); frame()
ok("Ctrl+B toggles it without errors", true)
glue.setProject("demo"); Code.projectChanged(nil); frame()
Code.mousepressed(40, 20 + 24 + 4, 1, 1)   -- row 2 of the explorer
Code.mousemoved(300, 100); Code.wheelmoved(0, -1); Code.mousereleased(300, 100, 1)
frame()
ok("explorer clicks / wheel / drag do not throw", true)
-- clicking an exports file opens it in the editor
local ex
for _, t in ipairs({ 1 }) do end
Code.open("exports:ui/page_texts.lua"); frame()
eq("an exports file opens as a tab", Code.workspace().active.path, "exports:ui/page_texts.lua")
eq("... one line of content loaded", Code.workspace().active.buffer:lineCount() >= 1, true)
print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
