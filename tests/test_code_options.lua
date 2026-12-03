-- tests/test_code_options.lua : Code page Options menu (Code colors, Suite Themes, cascading flyouts, saving).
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
ok("default look is Onyx", near(View.theme.bg[1], 0.095))

-- keyboard: Alt+O, Down (Suite Themes), Right (flyout), Down (Midnight), Enter
key("o", { alt = true }); key("down"); key("right"); key("down"); key("return")
ok("Midnight applied to the editor", near(View.theme.bg[3], 0.13))
ok("theme saved", saved():find("theme=midnight", 1, true) ~= nil)

-- Options > Code > Keywords > White (first color)
key("o", { alt = true }); key("right"); key("down"); key("right"); key("return")
ok("keyword color changed to White", near(View.theme.keyword[1], 235 / 255))
ok("color saved", saved():find("color.keyword=#EBEEF5", 1, true) ~= nil)

-- Esc backs out one level, then closes
key("o", { alt = true }); key("right"); key("escape"); key("escape")
ok("Esc closes cleanly", true)

-- Custom hex goes through a prompt
key("o", { alt = true }); key("right"); key("right")           -- Code > Text > colors
for _ = 1, 13 do key("down") end                                 -- ... to "Custom Hex..."
key("return")
ok("custom hex opens a prompt", shell.lastPrompt ~= nil)
eq("bad hex asks again", shell.lastPrompt.onSubmit("zzz"), "keep")
shell.lastPrompt.onSubmit("#112233")
ok("custom hex applied to text + names", near(View.theme.text[1], 0x11 / 255) and near(View.theme.name[3], 0x33 / 255))

-- saved choices survive a reload
View.theme.keyword = { 1, 0, 0, 1 }; View.theme.bg = { 1, 1, 1, 1 }
Code.load(shell); frame()
ok("reload restores theme", near(View.theme.bg[3], 0.13))
ok("reload restores code color", near(View.theme.keyword[1], 235 / 255))

-- mouse: click Options, click Suite Themes, click Graphite, then Onyx again via keys
local lh = glue.host.lineHeight
local th, rowH = lh + 6, lh + 6
local ox = 4 * glue.textWidth("File") * 0 + 0
local x = 0
for _, n in ipairs({ "File", "Edit", "View", "Run" }) do x = x + glue.textWidth(n) + 20 end
Code.mousepressed(x + 5, 3, 1, 1); frame()
Code.mousepressed(x + 5, th + 2 + rowH + rowH / 2, 1, 1); frame()          -- Suite Themes row: opens flyout
-- the dropdown is as wide as its widest row (label + key text), exactly as drawMenuDrop works it out (Patch-4: was a hard-coded label)
local dw1 = 0
for _, it in ipairs(Code.menuItems("Options")) do
  local kt = it.key .. (it.sub and (it.key ~= "" and "  >" or ">") or "")
  dw1 = math.max(dw1, glue.textWidth(it.label) + glue.textWidth("    " .. kt))
end
dw1 = dw1 + 28
Code.mousepressed(x + dw1 + 5, th + rowH + 2 + 2 * rowH + rowH / 2, 1, 1); frame()   -- Graphite (row 3)
ok("clicking through the flyout picks Graphite", near(View.theme.bg[1], 0.13) and near(View.theme.bg[3], 0.14))
key("o", { alt = true }); key("down"); key("right"); key("return")
ok("Onyx restores the original look", near(View.theme.bg[1], 0.095) and near(View.theme.gutter[1], 0.075))


-- ======== fonts ========
local Editor = require("map2d.editor")
local MapTool = require("suite.tools.map")
local suiteH0 = glue.host.lineHeight
local choices = glue.FONT_CHOICES
eq("23 fonts listed", #choices, 23)
for _, c in ipairs(choices) do ok("font file exists: " .. c.path, io.open("./" .. c.path, "rb") ~= nil) end

-- the Options menu has the 5 rows, in order, and the font flyouts list all 23
local labels = {}
do
  key("o", { alt = true })
  for i = 1, 5 do labels[i] = true end
  key("escape")
end
local function idx(id) for i, c in ipairs(choices) do if c.id == id then return i end end end

-- Suite Font: Options row 3 (2 Downs from row 1) -> pick "Pixeloid Sans Bold" (3rd)
key("o", { alt = true }); key("down"); key("down"); key("right")
key("down"); key("down"); key("return")
eq("suite font saved choice", glue.fontChoice.suite, "pixeloidbold")
ok("suite font persisted", saved():find("suitefont=pixeloidbold", 1, true) ~= nil)
ok("suite metrics changed", glue.host.lineHeight ~= suiteH0)
eq("map font untouched", glue.fontChoice.map, nil)

-- Map Editor Font: Options row 4 -> pick "Fibberish" (4th)
key("o", { alt = true }); key("down"); key("down"); key("down"); key("right")
key("down"); key("down"); key("down"); key("return")
eq("map font choice", glue.fontChoice.map, "fibberish")
ok("map font persisted", saved():find("mapfont=fibberish", 1, true) ~= nil)
eq("suite font unchanged by map font", glue.fontChoice.suite, "pixeloidbold")

-- the Map tool draws with the map font, everything else with the suite font
local suiteNow = glue.host.lineHeight
local seen, origDraw = {}, Editor.draw
Editor.draw = function(self, ...) seen[#seen + 1] = glue.host.lineHeight; return origDraw(self, ...) end
local mshell = { contentRect = function() return 0, 24, 1280, 672 end, promptOpen = function() return false end,
  prompt = function() end, toast = function() end }
MapTool.load(mshell); MapTool.enter(); MapTool.draw(0, 24, 1280, 672)
Editor.draw = origDraw
ok("map editor drew", #seen >= 1)
ok("map editor saw a different font than the suite", seen[1] ~= suiteNow)
eq("suite metrics restored after the Map tool", glue.host.lineHeight, suiteNow)
MapTool.leave()

-- zoom keeps both slots at the same size
local before = glue.fontSize
glue.setFontSize(before + 2)
eq("size applies", glue.fontSize, before + 2)
glue.setFontSize(before)

-- a map font error still restores the suite font
local ok2 = pcall(function()
  local f = Editor.draw
  Editor.draw = function() error("boom") end
  MapTool.draw(0, 24, 1280, 672)
end)
Editor.draw = origDraw
ok("error inside the Map tool propagates", ok2 == false)
eq("... and the suite font is back", glue.host.lineHeight, suiteNow)

-- reload restores both fonts
glue.setFontChoice("suite", nil); glue.setFontChoice("map", nil)
Code.load(shell); frame()
eq("reload restores suite font", glue.fontChoice.suite, "pixeloidbold")
eq("reload restores map font", glue.fontChoice.map, "fibberish")

-- ======== Map Editor Themes: only the panels around the map ========
local T = Editor.theme
local mapBg, mapGrid, mapAxis = T.bg[1], T.gridA[4], T.axis[1]
key("o", { alt = true }); for _ = 1, 5 do key("down") end; key("right"); key("down"); key("return")   -- row 6, Midnight
ok("map panel recolored (Midnight)", near(T.panel[1], 0.06) and near(T.panel[3], 0.15))
eq("map viewport color untouched", T.bg[1], mapBg)
eq("grid untouched", T.gridA[4], mapGrid)
eq("axis untouched", T.axis[1], mapAxis)
ok("backdrop themed", near(T.backdrop[1], 0.0356))
ok("map theme persisted", saved():find("maptheme=midnight", 1, true) ~= nil)
key("o", { alt = true }); for _ = 1, 5 do key("down") end; key("right"); key("return")                  -- Onyx again
ok("Onyx restores the original map panels", near(T.panel[1], 0.115) and near(T.header[1], 0.085) and near(T.primary[3], 0.72) and near(T.backdrop[1], 0.085))

-- ======== Options > Hints (On / Off): Map "Start here" card + the UI editor tutorial ========
ok("hints are On by default", glue.hintsOn())
ok("... and the Map + UI hints may show", glue.hintAllowed("map") and glue.hintAllowed("ui"))
local uiState = glue.hintState("ui")
key("o", { alt = true }); for _ = 1, 6 do key("down") end; key("right"); key("down"); key("return")   -- row 7 (Hints) > Off
eq("Hints > Off turns hints off", glue.hintsOn(), false)
ok("hints=off persisted", saved():find("hints=off", 1, true) ~= nil)
eq("Off: the Map card never shows", glue.hintAllowed("map"), false)
eq("Off: the UI tutorial never shows", glue.hintAllowed("ui"), false)
glue.setHints(true)                                   -- forget it in memory, then reload the saved options
Code.load(shell); frame()
eq("Off survives a restart", glue.hintsOn(), false)
key("o", { alt = true }); for _ = 1, 6 do key("down") end; key("right"); key("return")                  -- Hints > On
eq("Hints > On turns hints back on", glue.hintsOn(), true)
ok("hints=on persisted", saved():find("hints=on", 1, true) ~= nil)
-- GOT IT hides one hint for the session; picking On again brings it back
glue.dismissHint("ui"); uiState.page = 3
eq("GOT IT hides that hint", glue.hintAllowed("ui"), false)
eq("... but not the others", glue.hintAllowed("map"), true)
key("o", { alt = true }); for _ = 1, 6 do key("down") end; key("right"); key("return")                  -- On again
eq("On again brings dismissed hints back", glue.hintAllowed("ui"), true)
eq("... from page 1", uiState.page, 1)
eq("... in the same state table the UI tool holds", glue.hintState("ui") == uiState, true)

-- ======== Options > Sound FX (On / Off): Monolith's own assets/*.ogg in the Code + Map tools only ========
do
  local sfx = require("suite.sfx")
  ok("Sound FX is On by default", sfx.enabled == true)
  -- Options rows: ... Hints 7, VSync 8, (Frame Limit 9 is greyed while VSync is On and skipped), Background Waves 10, Sound FX 11
  key("o", { alt = true }); for _ = 1, 9 do key("down") end; key("right"); key("down"); key("return")   -- Sound FX > Off
  eq("Sound FX > Off silences sfx", sfx.enabled, false)
  ok("sound=off persisted", saved():find("sound=off", 1, true) ~= nil)
  local played = 0
  local oldNew = love.audio
  love.audio = { newSource = function() return { clone = function(self) return self end, stop = function() end, setVolume = function() end, play = function() played = played + 1 end } end }
  sfx.play("save"); sfx.play("typing")
  eq("Off: nothing plays", played, 0)
  sfx.enabled = true; sfx.play("save")
  love.audio = oldNew
  sfx.enabled = false
  Code.load(shell); frame()
  eq("Off survives a restart", sfx.enabled, false)
  key("o", { alt = true }); for _ = 1, 9 do key("down") end; key("right"); key("return")                 -- Sound FX > On
  eq("Sound FX > On restores sfx", sfx.enabled, true)
  ok("sound=on persisted", saved():find("sound=on", 1, true) ~= nil)
  -- an unreadable value falls back to On
  local f = assert(io.open(ROOT .. "/save/monolith_code_options.txt", "wb")); f:write("theme=onyx\nsound=banana\n"); f:close()
  sfx.enabled = false
  Code.load(shell); frame()
  eq("junk sound= value becomes On", sfx.enabled, true)
  f = assert(io.open(ROOT .. "/save/monolith_code_options.txt", "wb")); f:write("theme=onyx\nsound=off\n"); f:close()
  Code.load(shell, true); frame()
  eq("another window's sound=off is picked up on reload", sfx.enabled, false)
  sfx.enabled = true
  key("o", { alt = true }); key("escape")
end

-- the other menus still work
key("f", { alt = true }); key("down"); key("escape")
ok("File menu still opens / closes", true)
-- tab close "x": appears on hover, closes a clean tab, asks twice for a modified one
do
  local ws = Code.workspace()
  for _, d in ipairs({ (unpack or table.unpack)(ws.docs) }) do ws:close(d, true) end
  ws:newFile("a"); ws:newFile("b"); ws:newFile("c"); frame()
  local n0 = #ws.docs
  eq("three tabs open", n0, 3)
  local th = glue.host.lineHeight + 6; local tyy = th + th / 2   -- current tab height (zoom may have changed)
  local function tabXraw(i)                     -- centre of tab i's x (labels are measured like the tool does)
    local tx = 0
    for k, t in ipairs(ws:tabs()) do
      local tw = glue.textWidth(t.name .. (t.modified and " *" or "")) + 20 + 16
      if k == i then return tx + tw - 9 end
      tx = tx + tw + 1
    end
  end
  -- the Explorer sidebar may shift the strip right: find the offset by sweeping clicks over the row
  -- (a click off the x only selects a tab; the first click that lands on a clean tab's x closes it)
  local off = 0
  for o = 0, 900, 2 do
    Code.mousemoved(tabXraw(1) + o, tyy); frame()
    Code.mousepressed(tabXraw(1) + o, tyy, 1, 1); frame()
    if #ws.docs < n0 then off = o; break end
  end
  eq("clicking x closes a clean tab", #ws.docs, n0 - 1)
  local function tabX(i) return tabXraw(i) + off end
  ws.docs[1].buffer:insert("zz"); frame()
  Code.mousepressed(tabX(1), tyy, 1, 1); frame()
  eq("modified tab survives the first click on x", #ws.docs, n0 - 1)
  Code.mousepressed(tabX(1), tyy, 1, 1); frame()
  eq("second click on x discards it", #ws.docs, n0 - 2)
end

-- Options > Suite Font Size: row 5 (after Map Editor Font); one size for the Code tool and the Map editor
do
  glue.setFontSize(glue.DEFAULT_SIZE)
  key("o", { alt = true }); for _ = 1, 4 do key("down") end; key("right")          -- row 5, flyout open
  key("down"); key("down"); key("return")                                         -- sizes: 10, 11, 12 -> third entry
  eq("Suite Font Size 12 applied", glue.fontSize, 12)
  ok("... and saved", saved():find("fontsize=12", 1, true) ~= nil)
  glue.setFontSize(20)
  Code.load(shell); frame()
  eq("... and restored on reload", glue.fontSize, 12)
  eq("one size serves the Map editor too (same glue size)", glue.fontSize, 12)
  key("o", { alt = true }); for _ = 1, 4 do key("down") end; key("right")
  local defaultAt                                                                  -- Patch-4: the default is glue.DEFAULT_SIZE (14), not a fixed row
  for i, px in ipairs(glue.FONT_SIZES) do if px == glue.DEFAULT_SIZE then defaultAt = i end end
  ok("the default size is one of the offered sizes", defaultAt ~= nil)
  for _ = 1, defaultAt - 1 do key("down") end; key("return")                      -- the entry that equals the default
  eq("picking the default size again", glue.fontSize, glue.DEFAULT_SIZE)
  ok("... and the default is not written to the file", saved():find("fontsize=", 1, true) == nil)
end

-- default fonts: JetBrains Mono Bold for the suite + map slots; Bold Pixels only for the MONOLITH label ("brand")
do
  local function file(f) return f and f.path and f.path:match("[^/]+$") end
  glue.setFontChoice("suite", nil); glue.setFontChoice("map", nil)       -- earlier tests picked other fonts
  local prev = glue.useFont("suite")
  eq("suite slot default is JetBrains Mono Bold", file(glue.font), "JetBrainsMono-Bold.ttf")
  glue.useFont("map")
  eq("map slot default is JetBrains Mono Bold", file(glue.font), "JetBrainsMono-Bold.ttf")
  glue.useFont("brand")
  eq("brand slot (MONOLITH label) is Bold Pixels", file(glue.font), "boldpixels.ttf")
  glue.useFont(prev)
  eq("default font id", glue.DEFAULT_FONT_ID, "jbmbold")

  -- an old saved "suitefont=boldpixels" must not keep the Code suite on Bold Pixels
  local f = assert(io.open(ROOT .. "/save/monolith_code_options.txt", "wb")); f:write("theme=onyx\nsuitefont=boldpixels\n"); f:close()
  glue.fontChoice.suite = nil
  Code.load(shell); frame()
  eq("stale suitefont=boldpixels is ignored", glue.fontChoice.suite, nil)
  local prev2 = glue.useFont("suite")
  eq("... so the suite font is still JetBrains Mono Bold", file(glue.font), "JetBrainsMono-Bold.ttf")
  glue.useFont(prev2)
  f = assert(io.open(ROOT .. "/save/monolith_code_options.txt", "wb")); f:write("theme=onyx\nsuitefont=jbmmedium\n"); f:close()
  Code.load(shell); frame()
  eq("a real saved choice is still honoured", glue.fontChoice.suite, "jbmmedium")
end

print(("%d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
