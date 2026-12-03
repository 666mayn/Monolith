-- suite/tools/code/options.lua
-- The Code tool's Options: look (suite theme, map theme, code colors), fonts, hints, background waves,
-- VSync, Frame Limit and Sound FX, saved to / loaded from monolith_code_options.txt in LOVE's save folder.
-- Split out of suite/tools/code.lua ; the behaviour is unchanged.
--
-- CONTRACT
--   Options.new(env) -> o      env = {
--       palette  = C,                     the tool's chrome palette (tables are recolored IN PLACE)
--       shell    = function() -> shell,   the (sfx-wrapped) shell; may return nil before Code.load
--       relayout = function(),            called after a font / font-size change
--   }
--   o.load(reload)       read the file and apply everything (reload=true: another window changed it)
--   o.save()             write the file and tell the other windows (shell.broadcast "settings")
--   o.look()             the live look table { theme, mapTheme, colors }   (read-only for callers)
--   o.codeItems / o.themeItems / o.mapThemeItems / o.fontSizeItems / o.hintItems / o.waveItems /
--   o.vsyncItems / o.frameLimitItems / o.soundItems     menu rows for Options > ...      o.fontItems(slot)
-- Sound FX (Options > Sound FX > On / Off) only flips suite/sfx.lua's `enabled` flag, i.e. Monolith's own
-- assets/*.ogg for the Code and Map tools. The UI tool and ultimate_ui/ keep their own sounds and never read it.
-- Nothing here touches the editor, the workspace or any global.

local glue = require("suite.glue")
local code = require("code")
local WaveBG = require("suite.wavebg")
local themes = require("suite.themes")
local MapTool = require("suite.tools.map")
local FrameRate = require("suite.framerate")
local sfx = require("suite.sfx")

local Options = {}

function Options.new(env)
local C = env.palette
local View = code.View
-- `shell` is only known after Code.load; look it up at the moment of use
local shell = setmetatable({}, { __index = function(_, k) local s = env.shell(); return s and s[k] end })
local function relayout() env.relayout() end

local OPTIONS_PATH = "monolith_code_options.txt"

local function copyColor(c) return { c[1], c[2], c[3], c[4] or 1 } end
local function clamp01(v) return math.max(0, math.min(1, v)) end
local function shade(c, add, a) return { clamp01(c[1] + add), clamp01(c[2] + add), clamp01(c[3] + add), a or 1 } end
local function scale(c, k, a) return { clamp01(c[1] * k), clamp01(c[2] * k), clamp01(c[3] * k), a or 1 } end


-- the parts of the code text that can be recolored: theme key(s) in code/view.lua
local TOKENS = {
  { id = "text",     label = "Text",      keys = { "text", "name" } },
  { id = "keyword",  label = "Keywords",  keys = { "keyword" } },
  { id = "builtin",  label = "Functions", keys = { "builtin" } },
  { id = "number",   label = "Numbers",   keys = { "number" } },
  { id = "string",   label = "Strings",   keys = { "string" } },
  { id = "comment",  label = "Comments",  keys = { "comment" } },
  { id = "operator", label = "Operators", keys = { "operator" } },
  { id = "bracket",  label = "Brackets",  keys = { "bracket" } },
}

local PRESETS = {
  { "White", 235, 238, 245 }, { "Silver", 180, 186, 198 }, { "Grey", 125, 132, 148 },
  { "Red", 240, 100, 100 }, { "Orange", 245, 160, 90 }, { "Amber", 245, 205, 90 },
  { "Green", 130, 215, 120 }, { "Mint", 110, 225, 180 }, { "Cyan", 90, 215, 225 },
  { "Sky", 110, 180, 255 }, { "Blue", 100, 130, 245 }, { "Violet", 190, 140, 245 }, { "Pink", 245, 140, 200 },
}

local SYNTAX_DEFAULT = {}                         -- the shipped code colors, captured once
for _, t in ipairs(TOKENS) do SYNTAX_DEFAULT[t.id] = copyColor(View.theme[t.keys[1]]) end

local look = { theme = "onyx", mapTheme = "onyx", aiTheme = "onyx", colors = {} }   -- colors[tokenId] = { r, g, b, 1 } (only the customized ones)
local AI_LIMITS = { 60, 120, 160, 180, 250, 400, 600, 800, 2000 }
local aiLineLimit = 120

local themeById = themes.byId

local function toHex(c)
  return ("#%02X%02X%02X"):format(math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

local function parseHex(s)
  local h = tostring(s or ""):match("^%s*#?(%x%x%x%x%x%x)%s*$")
  if not h then return nil end
  return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, 1 }
end

local function tokenColor(tok) return look.colors[tok.id] or SYNTAX_DEFAULT[tok.id] end

-- push the current choices into the live palette (in place: the Explorer and every open view share these tables)
local function applyLook()
  local th = themeById(look.theme).code
  for k, c in pairs(th.chrome) do C[k] = copyColor(c) end
  for k, c in pairs(th.view) do View.theme[k] = copyColor(c) end
  for _, t in ipairs(TOKENS) do
    for _, key in ipairs(t.keys) do View.theme[key] = copyColor(tokenColor(t)) end
  end
  MapTool.applyTheme(look.mapTheme)
end

local function saveLook()
  local lines = { "theme=" .. look.theme, "maptheme=" .. look.mapTheme, "aitheme=" .. look.aiTheme,
                  "hints=" .. (glue.hintsOn() and "on" or "off"),
                  "waves=" .. WaveBG.level(), "sound=" .. (sfx.enabled and "on" or "off"),
                  "typing=" .. sfx.typingMode,
                  "ailinelimit=" .. tostring(aiLineLimit),
                  "devmode=" .. (glue.isDevMode() and "on" or "off") }
  if glue.fontChoice.suite then lines[#lines + 1] = "suitefont=" .. glue.fontChoice.suite end
  if glue.fontChoice.map then lines[#lines + 1] = "mapfont=" .. glue.fontChoice.map end
  if glue.fontSize ~= glue.DEFAULT_SIZE then lines[#lines + 1] = "fontsize=" .. glue.fontSize end
  for _, t in ipairs(TOKENS) do
    if look.colors[t.id] then lines[#lines + 1] = "color." .. t.id .. "=" .. toHex(look.colors[t.id]) end
  end
  for _, l in ipairs(FrameRate.optionLines()) do lines[#lines + 1] = l end
  pcall(love.filesystem.write, OPTIONS_PATH, table.concat(lines, "\n") .. "\n")
  if shell and shell.broadcast then shell.broadcast("settings") end     -- other windows re-read the file
end

local function loadLook(reload)
  look = { theme = "onyx", mapTheme = "onyx", aiTheme = "onyx", colors = {} }
  local ok, text = pcall(function()
    if love.filesystem.getInfo(OPTIONS_PATH) then return love.filesystem.read(OPTIONS_PATH) end
  end)
  local savedVSync, savedLimit
  local hints, suiteFont, mapFont, fontSize = true, nil, nil, glue.DEFAULT_SIZE
  local waves = "subtle"
  local sound = true
  local typing = "mechanical"
  local devMode = false
  aiLineLimit = 120
  if ok and text then
    for line in text:gmatch("[^\r\n]+") do
      local k, v = line:match("^([%w_.]+)=(.+)$")
      if k == "vsync" then savedVSync = v
      elseif k == "framelimit" then savedLimit = v
      elseif k == "theme" then look.theme = themeById(v).id
      elseif k == "maptheme" then look.mapTheme = themeById(v).id
      elseif k == "aitheme" then look.aiTheme = themeById(v).id
      elseif k == "hints" then hints = (v ~= "off")
      elseif k == "waves" then waves = v
      elseif k == "sound" then sound = (v ~= "off")          -- anything unreadable = On
      elseif k == "typing" then typing = v
      elseif k == "devmode" then devMode = (v == "on")
      elseif k == "ailinelimit" then
        local n = tonumber(v)
        for _, lim in ipairs(AI_LIMITS) do if lim == n then aiLineLimit = n; break end end
      -- Bold Pixels is reserved for the MONOLITH label now; an old saved "suitefont=boldpixels" (the previous
      -- default) must not keep the Code suite on it, so it is read as "no choice" = the JetBrains default.
      elseif k == "suitefont" then if v ~= "boldpixels" then suiteFont = v end
      elseif k == "mapfont" then mapFont = v
      elseif k == "fontsize" then fontSize = tonumber(v) or fontSize
      elseif k and k:match("^color%.") then
        local id, c = k:sub(7), parseHex(v)
        for _, t in ipairs(TOKENS) do if t.id == id and c then look.colors[id] = c end end
      end
    end
  end
  -- Only what really changed is applied, so a reload (another window changed an option) does not rebuild fonts
  -- or bring back a hint card that was put away with GOT IT.
  if not reload then glue.setHints(true) end
  if glue.hintsOn() ~= hints then glue.setHints(hints) end
  if glue.fontChoice.suite ~= suiteFont then glue.setFontChoice("suite", suiteFont) end
  if glue.fontChoice.map ~= mapFont then glue.setFontChoice("map", mapFont); MapTool.refreshFont() end
  if glue.fontSize ~= fontSize then glue.setFontSize(fontSize); relayout(); MapTool.refreshFont() end
  -- limit first, then VSync: anything unreadable becomes On / 60, never "unlimited"
  FrameRate.restore(savedVSync, savedLimit)
  if not WaveBG.setLevel(waves) then WaveBG.setLevel("subtle") end
  sfx.enabled = sound
  sfx.setTypingMode(typing)
  glue.setDevMode(devMode)
  applyLook()
  if reload and env.refreshExplorer then env.refreshExplorer() end
end

local function setTheme(id)
  look.theme = id; applyLook(); saveLook()
end

local function setMapTheme(id)
  look.mapTheme = id; applyLook(); saveLook()
end

local function setAiTheme(id)
  look.aiTheme = id; saveLook()
end

local function setFontSizePx(px)
  glue.setFontSize(px)
  relayout()
  MapTool.refreshFont()
  saveLook()
end

local function setFont(slot, id)
  glue.setFontChoice(slot, id)
  relayout()
  MapTool.refreshFont()
  saveLook()
end

local function setTokenColor(tok, c)
  look.colors[tok.id] = c and copyColor(c) or nil
  applyLook(); saveLook()
end

local function sameColor(a, b)
  return math.abs(a[1] - b[1]) < 0.01 and math.abs(a[2] - b[2]) < 0.01 and math.abs(a[3] - b[3]) < 0.01
end

local function customHex(tok)
  shell.prompt{
    label = "Custom color for " .. tok.label:lower() .. " (#RRGGBB)", text = toHex(tokenColor(tok)),
    onSubmit = function(text)
      local c = parseHex(text)
      if not c then shell.toast("Type a color like #C78FF5", 3, "error"); return "keep" end
      setTokenColor(tok, c)
    end,
  }
end

local function colorItems(tok)
  local items, cur = {}, tokenColor(tok)
  for _, p in ipairs(PRESETS) do
    local c = { p[2] / 255, p[3] / 255, p[4] / 255, 1 }
    items[#items + 1] = { label = p[1], key = sameColor(c, cur) and "current" or "", enabled = true,
                          run = function() setTokenColor(tok, c) end }
  end
  items[#items + 1] = { label = "Custom Hex...", key = "", enabled = true, run = function() customHex(tok) end }
  items[#items + 1] = { label = "Default", key = "", enabled = look.colors[tok.id] ~= nil, run = function() setTokenColor(tok, nil) end }
  return items
end

local function codeItems()
  local items = {}
  for _, t in ipairs(TOKENS) do
    items[#items + 1] = { label = t.label, key = toHex(tokenColor(t)), enabled = true, sub = function() return colorItems(t) end }
  end
  items[#items + 1] = { label = "Reset Code Colors", key = "", enabled = next(look.colors) ~= nil,
                        run = function() look.colors = {}; applyLook(); saveLook() end }
  return items
end

local function themeItems()
  local items = {}
  for _, t in ipairs(themes.list) do
    items[#items + 1] = { label = t.name, key = look.theme == t.id and "current" or "", enabled = true, run = function() setTheme(t.id) end }
  end
  return items
end

local function mapThemeItems()
  local items = {}
  for _, t in ipairs(themes.list) do
    items[#items + 1] = { label = t.name, key = look.mapTheme == t.id and "current" or "", enabled = true, run = function() setMapTheme(t.id) end }
  end
  return items
end

-- Options > Hints: On shows the first-run tips (each until you press GOT IT), Off never shows them.
-- Choosing On, even when it is already On, brings back hints you put away this session.
local function setHints(on)
  glue.setHints(on); saveLook()
  shell.toast(on and "Hints on" or "Hints off", 2)
end

local function hintItems()
  local on = glue.hintsOn()
  return {
    { label = "On",  key = on and "current" or "",     enabled = true, run = function() setHints(true) end },
    { label = "Off", key = (not on) and "current" or "", enabled = true, run = function() setHints(false) end },
  }
end

-- Options > Background Waves: the moving line pattern behind the Code editor text (GPU)
local function setWaves(id)
  WaveBG.setLevel(id); saveLook()
  shell.toast("Background waves: " .. id, 2)
end

local function waveItems()
  local items = {}
  for _, l in ipairs(WaveBG.levels) do
    items[#items + 1] = { label = l.name, key = WaveBG.level() == l.id and "current" or "", enabled = true,
                          run = function() setWaves(l.id) end }
  end
  return items
end

-- Options > Sound FX: On plays Monolith's own sounds (assets/*.ogg) in the Code and Map tools, Off silences them.
-- The UI tool / ultimate_ui keep their own sounds and are not affected.
local function setSound(on)
  sfx.enabled = on and true or false
  saveLook()
  shell.toast(on and "Sound FX on" or "Sound FX off", 2)
end

local function soundItems()
  local on = sfx.enabled
  return {
    { label = "On",  key = on and "current" or "",     enabled = true, run = function() setSound(true) end },
    { label = "Off", key = (not on) and "current" or "", enabled = true, run = function() setSound(false) end },
  }
end

-- Options > VSync: On = the display paces the window. Off = Monolith paces it to the Frame Limit below.
local function setVSyncOption(on)
  local ok, why = FrameRate.setVSync(on)
  saveLook()
  if not ok then shell.toast("VSync: " .. tostring(why or "the display did not take the VSync change") .. " (Frame Limit " .. FrameRate.limit() .. " is holding the speed)", 5, "error"); return end
  shell.toast(on and "VSync on" or ("VSync off - Frame Limit " .. FrameRate.limit() .. " fps"), 2.5)
end

local function vsyncItems()
  local on = FrameRate.vsyncOn()
  return {
    { label = "On",  key = on and "current" or "",     enabled = true, run = function() setVSyncOption(true) end },
    { label = "Off", key = (not on) and "current" or "", enabled = true, run = function() setVSyncOption(false) end },
  }
end

-- Options > Frame Limit: 60 / 144 / 240 / 360 / 500. Every row is only enabled while VSync is Off
-- (and FrameRate.setLimit refuses it again if anything else tries). There is no unlimited row.
local function setFrameLimitOption(n)
  local ok, why = FrameRate.setLimit(n)
  if not ok then shell.toast(tostring(why), 4, "error"); return end
  saveLook()
  shell.toast("Frame Limit " .. n .. " fps", 2.5)
end

local function frameLimitItems()
  local items, cur, free = {}, FrameRate.limit(), FrameRate.limitSelectable()
  for _, n in ipairs(FrameRate.LIMITS) do
    items[#items + 1] = { label = n .. " fps", key = cur == n and "current" or "", enabled = free, run = function() setFrameLimitOption(n) end }
  end
  return items
end

-- the 12 fonts of ultimate_ui/fonts/, for one font slot ("suite" or "map")
local function fontItems(slot)
  local items, cur = {}, glue.fontIdOf(slot)
  for _, f in ipairs(glue.FONT_CHOICES) do
    items[#items + 1] = { label = f.name, key = cur == f.id and "current" or "", enabled = true, run = function() setFont(slot, f.id) end }
  end
  return items
end

-- Options > Suite Font Size: one size for the Code tool and the Map editor (not the MONOLITH label)
local function fontSizeItems()
  local items = {}
  for _, px in ipairs(glue.FONT_SIZES) do
    local label = tostring(px) .. (px == glue.DEFAULT_SIZE and "  (default)" or "")
    items[#items + 1] = { label = label, key = glue.fontSize == px and "current" or "", enabled = true, run = function() setFontSizePx(px) end }
  end
  return items
end

local function setAiLineLimit(n)
  aiLineLimit = n
  saveLook()
  shell.toast("AI Line Function Limiter: " .. n .. " lines", 2.5)
end

local function aiLineLimitItems()
  local items = {}
  for _, n in ipairs(AI_LIMITS) do
    local label = n .. " lines" .. (n == 120 and "  (default)" or "")
    items[#items + 1] = { label = label, key = aiLineLimit == n and "current" or "", enabled = true,
                          run = function() setAiLineLimit(n) end }
  end
  return items
end

local function aiThemeItems()
  local items = {}
  for _, t in ipairs(themes.list) do
    items[#items + 1] = { label = t.name, key = look.aiTheme == t.id and "current" or "", enabled = true, run = function() setAiTheme(t.id) end }
  end
  return items
end

local function setTypingMode(id)
  local m = sfx.setTypingMode(id)
  saveLook()
  sfx.play("typing")
  shell.toast("Typing Sounds: " .. m.name, 2.5)
end

local function typingItems()
  local items = {}
  for _, m in ipairs(sfx.TYPING_MODES) do
    local label = m.name .. (m.isDefault and "  (default)" or "")
    items[#items + 1] = { label = label, key = sfx.typingMode == m.id and "current" or "", enabled = true,
                          run = function() setTypingMode(m.id) end }
  end
  return items
end

local function setDevMode(on)
  glue.setDevMode(on)
  saveLook()
  if env.refreshExplorer then env.refreshExplorer() end
  shell.toast(on and "Dev Mode on (Monolith codebase greenlisted)" or "Dev Mode off", 2.5)
end

local function devModeItems()
  local on = glue.isDevMode()
  return {
    { label = "On",  key = on and "current" or "",       enabled = true, run = function() setDevMode(true) end },
    { label = "Off", key = (not on) and "current" or "", enabled = true, run = function() setDevMode(false) end },
  }
end

return {
  load = loadLook, save = saveLook, look = function() return look end,
  codeItems = codeItems, themeItems = themeItems, mapThemeItems = mapThemeItems, aiThemeItems = aiThemeItems, fontSizeItems = fontSizeItems,
  hintItems = hintItems, waveItems = waveItems, vsyncItems = vsyncItems, frameLimitItems = frameLimitItems,
  soundItems = soundItems, typingItems = typingItems, typingLabel = function() return sfx.typingModeInfo().name end,
  aiLineLimit = function() return aiLineLimit end, aiLineLimitItems = aiLineLimitItems,
  devModeItems = devModeItems,
  fontItems = fontItems,
}
end

return Options
