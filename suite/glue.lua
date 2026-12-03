-- suite/glue.lua
-- The LÖVE adapter the code editor asks for (see the contract at the top of code/view.lua and
-- code/workspace.lua): `host`, `draw`, `fs`, key modifiers, and a clip stack. The only file in the
-- editor stack that touches love.*.
--
--   glue.host   { lineHeight, charWidth, clipboardGet, clipboardSet, fs }   (metrics update in place)
--   glue.draw   { rect, text, line, frame, clip, unclip }
--   glue.fs     { read, write, mtime }   files of the OPEN PROJECT only (see "filesystem" below)
--   glue.mods() -> { ctrl, alt, shift }  (cmd counts as ctrl on macOS)
--   glue.setFontSize(px) / glue.fontSize / glue.font
--   glue.setBaseClip(x, y, w, h | nil)   outer clip that d.clip / d.unclip never escape
--   glue.projectsDir()  real path of the folder that holds every project
--   glue.listProjects() / glue.createProject(name) / glue.setProject(name | nil)
--   glue.projectRoot()  real path of the open project, nil when none   (glue.root is an alias)
--   glue.hasProject() / glue.projectName()
--   glue.relPath(path)  project-relative form of a path, nil when it is not inside the open project
--   glue.locate(path)   real path -> project name, path inside it (nil when outside the projects folder)
--   glue.fileName(text) tidy a typed file name for saving, or nil + reason
--   glue.exists(rel, project) / glue.writeFile(project, rel, text)
--   glue.listFiles(project)    glue.listFolder(rel)
--   glue.editorRoot()   real path of Monolith's own folder (the no-project fallback, see suite/project.lua)
--   glue.sandboxRead/sandboxWrite/sandboxMtime/sandboxList   maps/ + levels/ of Monolith's own folder (no project open)
--   glue.readProjectBytes(rel) / glue.projectFileSize(rel)  binary-safe read / size of a file of the open project (the .love packer)
--   glue.writeReal(path, bytes) write ANYWHERE (build output), creating folders; glue.buildDir(name) default output folder
--   glue.startGame(root) -> job | nil, err   run `love <root>` detached, output to a log in the save folder
--   glue.stopGame(job)   glue.readLog(job) -> new text since the last call   (job = { log, pid, offset })

local glue = {}
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

------------------------------------------------------------------------- font --

-- first one that exists wins; if none does the default (proportional) font is used and the
-- draw table falls back to placing every glyph on the character grid.
glue.FONTS = {
  "ultimate_ui/fonts/font_jetbrains/JetBrainsMono-Bold.ttf",     -- default for the Code and Map tools
  "suite/fonts/boldpixels.ttf",
  "ultimate_ui/fonts/font_boldpixels/boldpixels.ttf",
  "suite/fonts/mono.ttf",
  "ultimate_ui/fonts/font_player_sans_mono/PlayerSansMono8x13-Classic.ttf",
}
glue.DEFAULT_SIZE = 14
-- The ONLY thing in the suite that keeps the pixel font: the MONOLITH label (top right, opens the settings
-- dropdown). It has its own font slot, "brand", so it never follows the Suite Font choice.
glue.BRAND_FONT = "ultimate_ui/fonts/font_boldpixels/boldpixels.ttf"
glue.BRAND_FONT_FALLBACK = "suite/fonts/boldpixels.ttf"

-- The fonts Options > Suite Font / Map Editor Font can pick (all of ultimate_ui/fonts/).
glue.FONT_CHOICES = {
  { id = "boldpixels",   name = "Bold Pixels",          path = "ultimate_ui/fonts/font_boldpixels/boldpixels.ttf" },
  { id = "pixeloid",     name = "Pixeloid Sans",        path = "ultimate_ui/fonts/font_pixeloid_sans/PixeloidSans.ttf" },
  { id = "pixeloidbold", name = "Pixeloid Sans Bold",   path = "ultimate_ui/fonts/font_pixeloid_sans/PixeloidSans-Bold.ttf" },
  { id = "fibberish",    name = "Fibberish",            path = "ultimate_ui/fonts/font_fibberish/fibberish.ttf" },
  { id = "psm8classic",  name = "Player Mono 8x8",      path = "ultimate_ui/fonts/font_player_sans_mono/PlayerSansMono8x8-Classic.ttf" },
  { id = "psm8bold",     name = "Player Mono 8x8 Bold", path = "ultimate_ui/fonts/font_player_sans_mono/PlayerSansMono8x8-Bold.ttf" },
  { id = "psm8italic",   name = "Player Mono 8x8 Italic", path = "ultimate_ui/fonts/font_player_sans_mono/PlayerSansMono8x8-Italic.ttf" },
  { id = "psm8light",    name = "Player Mono 8x8 Light", path = "ultimate_ui/fonts/font_player_sans_mono/PlayerSansMono8x8-Light.ttf" },
  { id = "psm13classic", name = "Player Mono 8x13",     path = "ultimate_ui/fonts/font_player_sans_mono/PlayerSansMono8x13-Classic.ttf" },
  { id = "psm13bold",    name = "Player Mono 8x13 Bold", path = "ultimate_ui/fonts/font_player_sans_mono/PlayerSansMono8x13-Bold.ttf" },
  { id = "psm13italic",  name = "Player Mono 8x13 Italic", path = "ultimate_ui/fonts/font_player_sans_mono/PlayerSansMono8x13-Italic.ttf" },
  { id = "psm13light",   name = "Player Mono 8x13 Light", path = "ultimate_ui/fonts/font_player_sans_mono/PlayerSansMono8x13-Light.ttf" },
  -- JetBrains Mono: smooth vector fonts (vector = true: normal hinting, linear filter, grid-safe metrics)
  { id = "jbmbold",      name = "JetBrains Mono Bold",          vector = true, path = "ultimate_ui/fonts/font_jetbrains/JetBrainsMono-Bold.ttf" },
  { id = "jbmxbold",     name = "JetBrains Mono ExtraBold",     vector = true, path = "ultimate_ui/fonts/font_jetbrains/JetBrainsMono-ExtraBold.ttf" },
  { id = "jbmxbolditalic", name = "JetBrains Mono ExtraBold Italic", vector = true, path = "ultimate_ui/fonts/font_jetbrains/JetBrainsMono-ExtraBoldItalic.ttf" },
  { id = "jbmmedium",    name = "JetBrains Mono Medium",        vector = true, path = "ultimate_ui/fonts/font_jetbrains/JetBrainsMono-Medium.ttf" },
  { id = "jbmlight",     name = "JetBrains Mono Light",         vector = true, path = "ultimate_ui/fonts/font_jetbrains/JetBrainsMono-Light.ttf" },
  { id = "jbmnlregular", name = "JetBrains Mono NL Regular",    vector = true, path = "ultimate_ui/fonts/font_jetbrains/JetBrainsMonoNL-Regular.ttf" },
  { id = "jbmnlmedium",  name = "JetBrains Mono NL Medium",     vector = true, path = "ultimate_ui/fonts/font_jetbrains/JetBrainsMonoNL-Medium.ttf" },
  { id = "jbmnlsemibold", name = "JetBrains Mono NL SemiBold",  vector = true, path = "ultimate_ui/fonts/font_jetbrains/JetBrainsMonoNL-SemiBold.ttf" },
  { id = "jbmnlbold",    name = "JetBrains Mono NL Bold",       vector = true, path = "ultimate_ui/fonts/font_jetbrains/JetBrainsMonoNL-Bold.ttf" },
  { id = "jbmnlxbold",   name = "JetBrains Mono NL ExtraBold",  vector = true, path = "ultimate_ui/fonts/font_jetbrains/JetBrainsMonoNL-ExtraBold.ttf" },
  { id = "jbmnllight",   name = "JetBrains Mono NL Light",      vector = true, path = "ultimate_ui/fonts/font_jetbrains/JetBrainsMonoNL-Light.ttf" },
}
glue.DEFAULT_FONT_ID = "jbmbold"         -- what an unset slot looks like (the first entry of glue.FONTS)

local host = { lineHeight = 16, charWidth = 8 }
glue.host = host
glue.fontSize = glue.DEFAULT_SIZE
local font, monospaced, textDy = nil, true, 0

-- Two font "slots": "suite" (everything: bars, Code, prompts) and "map" (only the Map tool while it
-- runs -- map.lua switches to it with glue.useFont("map") and back). Same size, own typeface.
-- glue.host's metrics always describe the ACTIVE slot (updated in place).
local slots, currentSlot = {}, "suite"
glue.fontChoice = { suite = nil, map = nil }      -- font id per slot; nil = the default chain in glue.FONTS

local function choicePath(id)
  for _, c in ipairs(glue.FONT_CHOICES) do if c.id == id then return c.path end end
end

local function isVector(path)
  for _, c in ipairs(glue.FONT_CHOICES) do if c.path == path then return c.vector and true or false end end
  return false
end

local function build(slot, px)
  local f, vector
  local own = choicePath(glue.fontChoice[slot])
  local paths = { own }
  if slot == "brand" then paths = { glue.BRAND_FONT, glue.BRAND_FONT_FALLBACK } end
  for _, path in ipairs(glue.FONTS) do paths[#paths + 1] = path end
  for _, path in ipairs(paths) do
    if love.filesystem.getInfo(path) then
      vector = isVector(path)
      -- pixel fonts: "mono" hinting; vector fonts (JetBrains): normal hinting so glyphs stay crisp
      local ok, res = pcall(love.graphics.newFont, path, px, vector and "normal" or "mono")
      if ok then f = res; break end
    end
  end
  if not f then f = love.graphics.newFont(px); vector = false end
  f:setFilter(vector and "linear" or "nearest", vector and "linear" or "nearest")
  local mw = f:getWidth("M")
  -- the string fast path needs a whole-pixel advance (the editor places the cursor on a charWidth grid);
  -- a fractional advance falls back to placing every glyph on the grid.
  local lhMul = vector and 1.0 or 1.2          -- JetBrains already has generous line spacing
  local lh = floor(f:getHeight() * lhMul + 0.5)
  slots[slot] = {
    font = f, monospaced = f:getWidth("i") == mw and mw == floor(mw),
    charWidth = ceil(mw), lineHeight = lh,
    textDy = floor((lh - f:getHeight()) / 2),
  }
end

local function activate(slot)
  local s = slots[slot]
  font, monospaced, textDy = s.font, s.monospaced, s.textDy
  host.charWidth, host.lineHeight = s.charWidth, s.lineHeight
  glue.font = s.font
  currentSlot = slot
end

function glue.setFontSize(px)
  px = max(8, min(48, floor(px or glue.DEFAULT_SIZE)))
  glue.fontSize = px
  build("suite", px); build("map", px)
  build("brand", glue.DEFAULT_SIZE)           -- the MONOLITH label keeps its size whatever the Suite Font Size is
  activate(currentSlot)
  return slots.suite.font
end

-- sizes offered by Options > Suite Font Size (the Code tool and the Map editor share the one size)
glue.FONT_SIZES = { 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24 }

-- pick a typeface (an id from glue.FONT_CHOICES, or nil for the default) for "suite" or "map"
function glue.setFontChoice(slot, id)
  if id ~= nil and not choicePath(id) then id = nil end
  glue.fontChoice[slot] = id
  if not slots[slot] then glue.setFontSize(glue.fontSize) else build(slot, glue.fontSize) end
  if slot == currentSlot then activate(slot) end
end

-- the id shown as "current" for a slot
function glue.fontIdOf(slot) return glue.fontChoice[slot] or glue.DEFAULT_FONT_ID end

-- Hints (Options > Hints): the first-run tips ("Start here" card in the Map tool, the 3-page tutorial in the
-- UI tool). ONE switch for all of them; Off = they never show. On = they show until you press GOT IT, which
-- hides that hint for the rest of the session. Picking On again (or switching Off > On) brings them all back.
-- The On/Off choice is saved by Options (monolith_code_options.txt); the GOT IT state is never saved.
glue.hints = { on = true }
local hintStates = {}                              -- hint id ("map", "ui") -> { dismissed = bool, page = n }

function glue.hintState(id)
  hintStates[id] = hintStates[id] or { dismissed = false, page = 1 }
  return hintStates[id]
end

function glue.hintsOn() return glue.hints.on end

-- may hint `id` show right now?  (hints On, and not put away with GOT IT this session)
function glue.hintAllowed(id) return glue.hints.on and not glue.hintState(id).dismissed end

function glue.dismissHint(id) glue.hintState(id).dismissed = true end

-- reset in place: callers (the UI tutorial) keep holding the same state tables
function glue.setHints(on)
  glue.hints.on = on and true or false
  if glue.hints.on then
    for _, st in pairs(hintStates) do st.dismissed, st.page = false, 1 end
  end
end

-- switch the font everything draws / measures with; returns the slot that was active
function glue.useFont(slot)
  local prev = currentSlot
  if not slots[slot] then glue.setFontSize(glue.fontSize) end
  if slot ~= currentSlot then activate(slot) end
  return prev
end

function glue.textWidth(s)
  s = tostring(s)
  if not s:find("[\128-\255]") then return #s * host.charWidth end     -- plain ASCII: one byte = one character, no allocation
  local n = 0
  for _ in tostring(s):gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + 1 end
  return n * host.charWidth
end

------------------------------------------------------------------------- draw --

local function setColor(c) love.graphics.setColor(c[1], c[2], c[3], c[4] or 1) end

local base   -- { x, y, w, h } or nil
local function applyScissor(r)
  if r then love.graphics.setScissor(floor(r[1]), floor(r[2]), max(0, ceil(r[3])), max(0, ceil(r[4])))
  else love.graphics.setScissor() end
end

function glue.setBaseClip(x, y, w, h)
  base = x and { x, y, w, h } or nil
  applyScissor(base)
end

local draw = {}
glue.draw = draw

function draw.rect(x, y, w, h, color)
  setColor(color)
  love.graphics.rectangle("fill", x, y, w, h)
end

function draw.text(s, x, y, color)
  if s == "" then return end
  setColor(color)
  love.graphics.setFont(font)
  x, y = floor(x), floor(y + textDy)
  if monospaced then
    love.graphics.print(s, x, y)
  elseif not s:find("[\128-\255]") then      -- plain ASCII: step by byte (no iterator, no new strings)
    local cw, print = host.charWidth, love.graphics.print
    for i = 1, #s do print(s:sub(i, i), x + (i - 1) * cw, y) end
  else
    local i, cw = 0, host.charWidth
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
      love.graphics.print(ch, x + i * cw, y)
      i = i + 1
    end
  end
end

-- 1px-ish line between two points
function draw.line(x1, y1, x2, y2, color, width)
  setColor(color)
  love.graphics.setLineWidth(width or 1)
  love.graphics.line(x1, y1, x2, y2)
  love.graphics.setLineWidth(1)
end

-- rectangle outline drawn INSIDE x,y,w,h
function draw.frame(x, y, w, h, color, t)
  t = t or 1
  setColor(color)
  love.graphics.rectangle("fill", x, y, w, t)
  love.graphics.rectangle("fill", x, y + h - t, w, t)
  love.graphics.rectangle("fill", x, y + t, t, h - 2 * t)
  love.graphics.rectangle("fill", x + w - t, y + t, t, h - 2 * t)
end

local clipScratch = { 0, 0, 0, 0 }      -- applyScissor only reads it, so one table serves every clip call
function draw.clip(x, y, w, h)
  local r = clipScratch
  if base then
    local x1, y1 = max(x, base[1]), max(y, base[2])
    local x2, y2 = min(x + w, base[1] + base[3]), min(y + h, base[2] + base[4])
    r[1], r[2], r[3], r[4] = x1, y1, max(0, x2 - x1), max(0, y2 - y1)
  else
    r[1], r[2], r[3], r[4] = x, y, w, h
  end
  applyScissor(r)
end

function draw.unclip() applyScissor(base) end

------------------------------------------------------------------------ input --

function glue.mods()
  local down = love.keyboard.isDown
  -- Cmd counts as Ctrl on macOS only; on Windows / Linux the Win / Super key must not fire save, paste, ...
  local mac = love.system and love.system.getOS and love.system.getOS() == "OS X"
  return {
    ctrl = down("lctrl", "rctrl") or (mac and down("lgui", "rgui")) or false,
    alt = down("lalt", "ralt"),
    shift = down("lshift", "rshift"),
  }
end

host.clipboardGet = function() return love.system.getClipboardText() or "" end
host.clipboardSet = function(s) love.system.setClipboardText(s or "") end

------------------------------------------------------------------- filesystem --
-- Monolith's own source code is NOT editable from inside Monolith.
--
-- Every project is a folder inside <Monolith folder>/my_projects/. The editor tools can list, read,
-- write and run files there and nowhere else: all of it goes through this section, which only
-- accepts paths inside the OPEN project.
--
-- love.filesystem can list and read that folder but only writes to LÖVE's save folder, so files are
-- written with io.open on the real path. This needs Monolith to run from a folder (`love .`), not
-- from a .love file or fused exe.
-- love.filesystem shows the Monolith folder and the save folder as one merged tree, so anything that
-- resolves to the SAVE folder is treated as not existing (see info()).

glue.PROJECTS = "my_projects"

local projectName_     -- name of the open project, or nil
local crlf = {}        -- paths that were CRLF on disk: written back the same way (Buffer works in LF)

local function isWindows() return love.system and love.system.getOS and love.system.getOS() == "Windows" end

local function slashes(p) return (tostring(p or ""):gsub("\\", "/")) end

local function saveReal(name)
  local dir = love.filesystem.getSaveDirectory()
  if not dir then return nil end
  return slashes(dir):gsub("/+$", "") .. "/" .. name
end

local function isAbsolute(p) return (p:match("^/") or p:match("^%a:[/\\]") or p:match("^\\\\")) and true or false end
glue.isAbsolute = isAbsolute

function glue.projectsDir()
  local src = love.filesystem.getSource()
  if not src then return nil end
  return slashes(src):gsub("/+$", "") .. "/" .. glue.PROJECTS
end

-- love.filesystem.getInfo, limited to things that really live in Monolith's folder
local function info(vpath)
  local i = love.filesystem.getInfo(vpath)
  if not i then return nil end
  local real = love.filesystem.getRealDirectory and love.filesystem.getRealDirectory(vpath)
  local save = love.filesystem.getSaveDirectory()
  if real and save and slashes(real):gsub("/+$", "") == slashes(save):gsub("/+$", "") then return nil end
  return i
end

-- names Windows refuses (or worse, maps to a device) whatever the extension: con, nul, com1, con.txt ...
local RESERVED = { con = 1, prn = 1, aux = 1, nul = 1 }
for i = 1, 9 do RESERVED["com" .. i], RESERVED["lpt" .. i] = 1, 1 end
-- The console devices, and COM/LPT with a superscript digit (UTF-8 for 1 2 3: C2 B9, C2 B2, C2 B3).
-- Paper test only: not yet checked on a real Windows machine.
RESERVED["conin$"], RESERVED["conout$"] = 1, 1
for _, sup in ipairs({ "\194\185", "\194\178", "\194\179" }) do RESERVED["com" .. sup], RESERVED["lpt" .. sup] = 1, 1 end

-- "a/./b" -> "a/b"; nil for anything that could climb out of a folder or confuse the OS
local function safeRel(p)
  local out = {}
  for seg in slashes(p):gmatch("[^/]+") do
    if seg ~= "." then
      if seg:find('[%c:*?"<>|]') or seg:find("[%. ]$") then return nil end   -- covers ".."
      -- Windows ignores spaces between the name and its dot, so "con .lua" is CON
      if RESERVED[((seg:match("^([^%.]*)") or ""):gsub(" +$", "")):lower()] then return nil end
      out[#out + 1] = seg
    end
  end
  if #out == 0 then return nil end
  return table.concat(out, "/")
end

-- an absolute path with the projects folder taken off the front, or nil when it is somewhere else
local function underProjects(path)
  local base = glue.projectsDir()
  if not base then return nil end
  local p = slashes(path)
  local head, want = p:sub(1, #base + 1), base .. "/"
  if isWindows() then head, want = head:lower(), want:lower() end
  if head ~= want then return nil end
  return p:sub(#base + 2)
end

local function shellQuote(sv)
  if isWindows() then return '"' .. (sv:gsub('"', "")) .. '"' end
  return "'" .. (sv:gsub("'", "'\\''")) .. "'"
end

-- make a REAL folder (and its parents) if it is missing. Returns true when it exists afterwards.
local function mkdirs(real)
  local function exists()
    local f = io.open(real .. "/.monolith_probe", "wb")
    if f then f:close(); os.remove(real .. "/.monolith_probe"); return true end
    return false
  end
  if exists() then return true end
  if isWindows() then pcall(os.execute, 'mkdir "' .. (real:gsub("/", "\\")) .. '" >nul 2>nul')
  else pcall(os.execute, "mkdir -p " .. shellQuote(real) .. " 2>/dev/null") end
  return exists()
end

------------------------------------------------------------------- projects --

function glue.makeProjectsFolder()
  local dir = glue.projectsDir()
  return dir ~= nil and mkdirs(dir)
end

local function validListed(name)
  return name:sub(1, 1) ~= "." and safeRel(name) == name and not name:find("/")
end

-- every project, alphabetically
function glue.listProjects()
  local out = {}
  if not info(glue.PROJECTS) then return out end
  for _, name in ipairs(love.filesystem.getDirectoryItems(glue.PROJECTS)) do
    local i = validListed(name) and info(glue.PROJECTS .. "/" .. name)
    if i and i.type == "directory" then out[#out + 1] = name end
  end
  table.sort(out, function(a, b) return a:lower() < b:lower() end)
  return out
end

-- the listed spelling of a project name (case-insensitive, as Windows folders are), or nil
function glue.findProject(name)
  name = tostring(name or ""):lower()
  for _, p in ipairs(glue.listProjects()) do
    if p:lower() == name then return p end
  end
end

-- Returns the new project's name, or nil + a message that is fit for a toast.
function glue.createProject(name)
  name = tostring(name or ""):match("^%s*(.-)%s*$")
  if name == "" then return nil, "Type a name for the project" end
  if #name > 48 or not name:match("^[A-Za-z0-9][A-Za-z0-9 _%-]*$") or RESERVED[name:lower()] then
    return nil, "Project names: letters, numbers, spaces, - and _ (up to 48)"
  end
  if glue.findProject(name) then return nil, "A project named " .. glue.findProject(name) .. " already exists" end
  local dir = glue.projectsDir()
  if not dir or not mkdirs(dir .. "/" .. name) or not glue.findProject(name) then
    return nil, "Could not create a folder in " .. tostring(dir)
  end
  glue.seedProject(name)
  return name
end

-- Every new project starts hot-reload ready: a main.lua that requires "hotagent" first. The agent itself is NOT
-- copied into the project (users could edit or delete it and sabotage their own reloader): it stays in Monolith's
-- libs/ and Run puts it on the game's LUA_PATH (see suite/runner.lua).
-- Best effort (the project is already created).
glue.HOT_MAIN = [[pcall(require, "hotagent")   -- live reload while you press F5 in Monolith (does nothing otherwise)

function love.load()
end

function love.update(dt)
end

function love.draw()
  love.graphics.print("Hello from " .. (love.filesystem.getIdentity() or "your game"), 20, 20)
end
]]
function glue.seedProject(name)
  pcall(function()
    if not glue.exists("main.lua", name) then glue.writeFile(name, "main.lua", glue.HOT_MAIN) end
  end)
end

-- Open a project by name (nil closes it). Returns true, or nil + message.
function glue.setProject(name)
  if name ~= nil then
    local found = glue.findProject(name)
    if not found then return nil, "No project named " .. tostring(name) end
    name = found
  end
  projectName_ = name
  crlf = {}                  -- line-ending memory is per path: stale across projects
  return true
end

function glue.hasProject() return projectName_ ~= nil end
function glue.projectName() return projectName_ end
function glue.projectRoot() return projectName_ and (glue.projectsDir() .. "/" .. projectName_) or nil end
glue.root = glue.projectRoot

-- real path (e.g. a dropped file) -> project name, path inside it ("" for the project folder itself)
function glue.locate(path)
  local rest = underProjects(path)
  if not rest then return nil end
  local name, rel = rest:gsub("/+$", ""):match("^([^/]+)/?(.*)$")
  name = name and glue.findProject(name)
  if not name then return nil end
  if rel ~= "" then
    rel = safeRel(rel)
    if not rel then return nil end
  end
  return name, rel
end

-- the project-relative form of a path, or nil when it is not inside the open project
function glue.relPath(path)
  if not projectName_ or type(path) ~= "string" then return nil end
  if isAbsolute(path) then
    local name, rel = glue.locate(path)
    if name ~= projectName_ or rel == "" then return nil end
    return rel
  end
  return safeRel(path)
end

---------------------------------------------------------------------- files --

-- editable text files: what Open lists, and what Save As will create
glue.TEXT_EXT = { lua = 1, md = 1, txt = 1, json = 1, glsl = 1, frag = 1, vert = 1, cfg = 1, toml = 1,
                  csv = 1, ini = 1, yml = 1, yaml = 1, bat = 1, sh = 1, py = 1, gitignore = 1 }
glue.SKIP_DIRS = { [".git"] = 1, node_modules = 1, build = 1, dist = 1, [".idea"] = 1, [".vscode"] = 1 }

local function wantedFile(name)
  local ext = name:match("%.([%w_]+)$")
  return ext and glue.TEXT_EXT[ext:lower()]
end
glue.isTextFile = function(name) return wantedFile(name) and true or false end

-- a typed Save As name -> clean project-relative path (".lua" added when there is no extension)
function glue.fileName(text)
  text = slashes(tostring(text or ""):match("^%s*(.-)%s*$"))
  if text == "" then return nil, "Type a file name" end
  local rel = not isAbsolute(text) and text:sub(-1) ~= "/" and safeRel(text)
  if not rel then return nil, "Use a name inside the project, like main.lua or scripts/player.lua" end
  if not rel:match("[^/]+$"):find("%.") then rel = rel .. ".lua" end
  if not wantedFile(rel) then return nil, "Monolith saves text files (.lua, .txt, .md, .json ...)" end
  return rel
end

local function vpath(project, rel) return glue.PROJECTS .. "/" .. project .. "/" .. rel end

-- is there a file or folder at rel in `project` (default: the open one)?
function glue.exists(rel, project)
  project = project or projectName_
  rel = project and safeRel(rel)
  return rel ~= nil and info(vpath(project, rel)) ~= nil
end

-- Write `text` to the REAL file `path` so an interrupted or failed write can never leave a half-written or
-- empty file behind: the bytes go to a sibling temp file first, are read back (size check), and only then
-- replace the target. If the replace is refused the target is untouched and the temp file is removed.
local function atomicWrite(path, text)
  if type(path) ~= "string" or path == "" then return nil, "no path to write" end
  if type(text) ~= "string" then return nil, "nothing to write (expected text, got " .. type(text) .. ")" end
  local tmp = path .. ".monolith-tmp"
  local f, err = io.open(tmp, "wb")
  if not f then return nil, tostring(err or "write failed") end
  local ok, werr = f:write(text)
  local flushed = ok and f:flush()
  local closed, cerr = f:close()
  if not ok or not flushed or not closed then
    os.remove(tmp)
    return nil, tostring(werr or cerr or "write failed")
  end
  local chk = io.open(tmp, "rb")                       -- the temp file must hold exactly what we meant to write
  local size = chk and chk:seek("end")
  if chk then chk:close() end
  if size ~= #text then os.remove(tmp); return nil, "write failed (disk full?)" end
  local renamed = os.rename(tmp, path)
  if not renamed then
    -- Windows will not rename over an existing file: move the old one aside, swap, and put it back on failure.
    -- Only ever for a regular file: a FOLDER at `path` must never be moved aside (or deleted) by a save.
    local probe = io.open(path, "rb")
    local isFile = false
    if probe then
      local a, e = probe:read(1)
      isFile = not (a == nil and e ~= nil)             -- reading a folder fails with "Is a directory"
      probe:close()
    end
    if not isFile then os.remove(tmp); return nil, "cannot replace " .. path end
    local bak = path .. ".monolith-old"
    os.remove(bak)
    if os.rename(path, bak) then
      if os.rename(tmp, path) then os.remove(bak); return true end
      os.rename(bak, path)                              -- restore the original
    end
    os.remove(tmp)
    return nil, "cannot replace " .. path
  end
  return true
end

local function writeUnder(root, rel, text)
  assert(type(root) == "string" and root ~= "", "writeUnder: root must be a path")
  assert(type(rel) == "string" and rel ~= "", "writeUnder: rel must be a path")
  local dir = rel:match("^(.*)/[^/]*$")
  if dir and not mkdirs(root .. "/" .. dir) then return nil, "cannot create folder " .. dir end
  return atomicWrite(root .. "/" .. rel, text)
end

local function writeAt(project, rel, text) return writeUnder(glue.projectsDir() .. "/" .. project, rel, text) end

-- write into a named project, which need not be the open one (Save As into another project)
function glue.writeFile(project, rel, text)
  local name = glue.findProject(project)
  if not name then return nil, "No project named " .. tostring(project) end
  local clean = safeRel(rel)
  if not clean or isAbsolute(rel) then return nil, "That file name is not allowed" end
  return writeAt(name, clean, text)
end

-- Monolith's own folder (where main.lua lives). The "no project" fallback of suite/project.lua.
function glue.editorRoot()
  local src = love.filesystem.getSource()
  return src and (slashes(src):gsub("/+$", "")) or nil
end

-- Real-path helpers for the build tool: the output folder can be anywhere the user names.
glue.mkdirs = mkdirs

function glue.writeReal(path, bytes)
  path = slashes(path)
  if not isAbsolute(path) then return nil, "Output path must be absolute" end
  if path:find("%c") or ("/" .. path .. "/"):find("/%.%./", 1) then return nil, "Output path is not allowed" end
  local dir = path:match("^(.*)/[^/]*$")
  if dir and dir ~= "" and not mkdirs(dir) then return nil, "cannot create folder " .. dir end
  return atomicWrite(path, bytes)
end

-- "/root//suite", "/root/./suite", "/root/suite/." and backslash spellings all mean the same folder, so they
-- are collapsed (compare-only: the caller keeps the path as typed) before the Monolith-folder rule looks at the prefix.
local function collapsePath(p)
  p = slashes(p):gsub("/+", "/")
  repeat local n; p, n = p:gsub("/%./", "/") until n == 0
  p = p:gsub("/%.$", ""):gsub("/+$", "")
  return p
end

-- Is `dir` somewhere a build may be written? Absolute, no "..", and never inside Monolith's own folder
-- (suite/, code/, ultimate_ui/ ...) apart from build/ and my_projects/. Returns true, or nil + reason.
function glue.checkOutputDir(dir)
  dir = slashes(dir)
  if dir == "" or not isAbsolute(dir) then return nil, "Type an absolute folder path, like C:/builds or /home/me/builds" end
  if dir:find("%c") or ("/" .. dir .. "/"):find("/%.%./", 1) then return nil, "That folder path is not allowed" end
  local root = glue.editorRoot()
  if root then
    local d, r = collapsePath(dir), collapsePath(root)
    if isWindows() then d, r = d:lower(), r:lower() end
    if d == r or d:sub(1, #r + 1) == r .. "/" then
      local rest = d:sub(#r + 2)
      local top = rest:match("^([^/]+)")
      if top ~= "build" and top ~= glue.PROJECTS then
        return nil, "Build output cannot go inside Monolith's own folders (use build/ or a folder outside Monolith)"
      end
    end
  end
  return true
end

-- default folder for a project's build output: <Monolith folder>/build/<project>/ (already in .gitignore)
function glue.buildDir(name)
  local root = glue.editorRoot()
  if not root then return nil end
  return root .. "/build/" .. tostring(name or "game"):gsub("[^%w_%-]+", "_")
end

-- binary-safe read of one file of the open project (project-relative), nil + reason when it is not there
function glue.readProjectBytes(rel)
  if not projectName_ then return nil, "No project open" end
  rel = safeRel(rel or "")
  if not rel then return nil, "bad path" end
  local p = vpath(projectName_, rel)
  local i = info(p)
  if not i or i.type ~= "file" then return nil, "cannot read " .. rel end
  local data, err = love.filesystem.read(p)
  if type(data) ~= "string" then return nil, tostring(err or ("cannot read " .. rel)) end
  return data, i.size
end

-- size in bytes of one file of the open project, nil when it is not there
function glue.projectFileSize(rel)
  if not projectName_ then return nil end
  rel = safeRel(rel or "")
  local i = rel and info(vpath(projectName_, rel))
  return i and i.type == "file" and (i.size or 0) or nil
end

-- NO PROJECT OPEN: Monolith's own maps/ and levels/ stay usable so the Map tool can be tried standalone. This is
-- deliberately limited to those two data folders (Monolith's source is never editable from inside Monolith).
local SANDBOX_AREAS = { maps = true, levels = true }

local function sandboxRel(path)
  local rel = type(path) == "string" and not isAbsolute(path) and safeRel(path)
  if not rel then return nil end
  local top = rel:match("^([^/]+)")
  if not SANDBOX_AREAS[top] or rel == top then return nil end
  return rel
end

function glue.sandboxRead(path)
  local rel = sandboxRel(path)
  if not rel then return nil, "Open a project first (File > New Project)" end
  local i = info(rel)
  if not i or i.type ~= "file" then return nil, "cannot read " .. path end
  local text, err = love.filesystem.read(rel)
  if type(text) ~= "string" then return nil, tostring(err or ("cannot read " .. path)) end
  return text
end

function glue.sandboxWrite(path, text)
  local rel = sandboxRel(path)
  local root = glue.editorRoot()
  if not rel or not root then return nil, "Open a project first (File > New Project)" end
  return writeUnder(root, rel, text)
end

function glue.sandboxMtime(path)
  local rel = sandboxRel(path)
  local i = rel and info(rel)
  return i and i.modtime and (i.modtime .. ":" .. tostring(i.size or "")) or nil
end

-- one folder (project-relative style, "maps" or "maps/sub") of Monolith's own folder: dirs, files
function glue.sandboxList(dirRel)
  local dirs, files = {}, {}
  dirRel = slashes(dirRel or ""):gsub("/+$", "")
  local top = dirRel:match("^([^/]+)")
  if not SANDBOX_AREAS[top] or not safeRel(dirRel) then return dirs, files end
  if not info(dirRel) then return dirs, files end
  for _, name in ipairs(love.filesystem.getDirectoryItems(dirRel)) do
    local i = info(dirRel .. "/" .. name)
    if i and i.type == "directory" then dirs[#dirs + 1] = name elseif i then files[#files + 1] = name end
  end
  return dirs, files
end

local fs = {}
glue.fs = fs
host.fs = fs

local function refuse() return nil, projectName_ and "That file is outside the open project" or "No project open (make or open one from File in the Code tool)" end

-- The UI editor's BACKUP copies (<Monolith folder>/ultimate_ui/exports/) can be opened and edited from the Code
-- tool's explorer. (With a project open the UI editor ALSO writes each export straight into the project, see
-- suite/project.lua and suite/tools/ui.lua; this folder is the safety copy.) They are addressed as
-- "exports:<path>" -- the colon can never appear in a project path (safeRel refuses it), so the two can not be confused.
-- Similarly, "tools:<path>" addresses <Monolith folder>/tools/ (always enabled) and "dev:<path>" addresses
-- Monolith's own codebase when Dev Mode is enabled (Options > Dev Mode > On).
glue.EXPORTS = "ultimate_ui/exports"
glue.TOOLS = "tools"
glue.devMode = false

function glue.isDevMode() return glue.devMode == true end
function glue.setDevMode(on) glue.devMode = on and true or false end

local function sourceSubdir(sub)
  local src = love.filesystem.getSource()
  if not src then return nil end
  local base = slashes(src):gsub("/+$", "")
  return sub ~= "" and (base .. "/" .. sub) or base
end

function glue.exportsDir() return sourceSubdir(glue.EXPORTS) end
function glue.toolsDir() return sourceSubdir(glue.TOOLS) end

local function prefixedRel(path, prefix)
  local r = type(path) == "string" and path:match("^" .. prefix .. ":(.+)$")
  return r and safeRel(r) or nil
end

local function exportsRel(path) return prefixedRel(path, "exports") end
local function toolsRel(path) return prefixedRel(path, "tools") end
local function devRel(path) return glue.devMode and prefixedRel(path, "dev") or nil end

glue.exportsRel = exportsRel
glue.toolsRel = toolsRel
glue.devRel = devRel
function glue.exportPath(rel) return "exports:" .. rel end
function glue.toolPath(rel) return "tools:" .. rel end
function glue.devPath(rel) return "dev:" .. rel end

local function virtualTarget(path)
  local ex = exportsRel(path)
  if ex then return { vdir = glue.EXPORTS, dir = glue.exportsDir(), rel = ex, err = "no exports folder" } end
  local tl = toolsRel(path)
  if tl then return { vdir = glue.TOOLS, dir = glue.toolsDir(), rel = tl, err = "no tools folder" } end
  local dv = devRel(path)
  if dv then return { vdir = "", dir = glue.editorRoot(), rel = dv, err = "no Monolith folder" } end
  return nil
end

local function vJoin(base, rel)
  if base == "" then return rel end
  return rel ~= "" and (base .. "/" .. rel) or base
end

-- Opening reads, splits, lints and lexes the whole text, so a huge .csv / .json / .txt would freeze or exhaust memory.
glue.MAX_OPEN_BYTES = 8 * 1024 * 1024
local function tooBig(i, path)
  if i and type(i.size) == "number" and i.size > glue.MAX_OPEN_BYTES then
    return nil, ("file too large to open (%.1f MB, limit %d MB): %s"):format(i.size / 1048576, glue.MAX_OPEN_BYTES / 1048576, path)
  end
end

function fs.read(path)
  local vt = virtualTarget(path)
  if vt then
    local vp = vJoin(vt.vdir, vt.rel)
    local i = love.filesystem.getInfo(vp)
    if not i or i.type ~= "file" then return nil, "cannot read " .. path end
    do local nb, why = tooBig(i, path); if why then return nb, why end end
    local text, err = love.filesystem.read(vp)
    if type(text) ~= "string" then return nil, tostring(err or ("cannot read " .. path)) end
    crlf[path] = text:find("\r\n", 1, true) ~= nil or nil
    return text
  end
  local rel = glue.relPath(path)
  if not rel then return refuse() end
  local p = vpath(projectName_, rel)
  local i = info(p)
  if not i or i.type ~= "file" then return nil, "cannot read " .. path end
  do local nb, why = tooBig(i, path); if why then return nb, why end end
  local text, err = love.filesystem.read(p)
  if type(text) ~= "string" then return nil, tostring(err or ("cannot read " .. path)) end
  crlf[rel] = text:find("\r\n", 1, true) ~= nil or nil
  return text
end

function fs.write(path, text)
  -- Check the body BEFORE the CRLF gsub below, which would throw on nil / number / table
  if type(text) ~= "string" then return nil, "nothing to write (expected text, got " .. type(text) .. ")" end
  local vt = virtualTarget(path)
  if vt then
    if crlf[path] then text = text:gsub("\r?\n", "\r\n") end
    if not vt.dir then return nil, vt.err end
    return writeUnder(vt.dir, vt.rel, text)
  end
  local rel = glue.relPath(path)
  if not rel then return refuse() end
  if crlf[rel] then text = text:gsub("\r?\n", "\r\n") end
  return writeAt(projectName_, rel, text)
end

function fs.mtime(path)
  local vt = virtualTarget(path)
  if vt then
    local i = love.filesystem.getInfo(vJoin(vt.vdir, vt.rel))
    return i and i.modtime and (i.modtime .. ":" .. tostring(i.size or "")) or nil
  end
  local rel = glue.relPath(path)
  local i = rel and info(vpath(projectName_, rel))
  if not i or not i.modtime then return nil end
  return i.modtime .. ":" .. tostring(i.size or "")
end

-- one folder of the open project (project-relative, "" = the root): returns dirs, files (names only)
function glue.listFolder(rel)
  local dirs, files = {}, {}
  if not projectName_ then return dirs, files end
  rel = slashes(rel):gsub("/+$", "")
  if rel ~= "" then
    rel = safeRel(rel)
    if not rel then return dirs, files end
  end
  local dir = glue.PROJECTS .. "/" .. projectName_ .. (rel ~= "" and ("/" .. rel) or "")
  if not info(dir) then return dirs, files end
  for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
    local i = info(dir .. "/" .. name)
    if i and i.type == "directory" then dirs[#dirs + 1] = name elseif i then files[#files + 1] = name end
  end
  return dirs, files
end

local function listVirtualDir(base, rel, skipRoot)
  local dirs, files = {}, {}
  rel = slashes(rel or ""):gsub("/+$", "")
  if rel ~= "" then
    rel = safeRel(rel)
    if not rel then return dirs, files end
  end
  local dir = vJoin(base, rel)
  if dir ~= "" then
    local i = love.filesystem.getInfo(dir)
    if not i or i.type ~= "directory" then return dirs, files end
  end
  for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
    if not (rel == "" and skipRoot and skipRoot[name]) then
      local ni = love.filesystem.getInfo(vJoin(dir, name))
      if ni and ni.type == "directory" then dirs[#dirs + 1] = name elseif ni then files[#files + 1] = name end
    end
  end
  return dirs, files
end

-- one folder of exports/ ("" = the root): dirs, files (names only). Empty when there is no exports/ yet.
function glue.listExports(rel) return listVirtualDir(glue.EXPORTS, rel) end

-- one folder of tools/ ("" = the root): dirs, files (names only). Always available by default.
function glue.listTools(rel) return listVirtualDir(glue.TOOLS, rel) end

-- one folder of Monolith's own root ("" = the root): dirs, files (names only). Only populated when Dev Mode is on.
local DEV_SKIP_ROOT = { my_projects = true, tools = true }
function glue.listDev(rel)
  if not glue.devMode then return {}, {} end
  return listVirtualDir("", rel, DEV_SKIP_ROOT)
end

local MAX_DEPTH = 10

-- project-relative paths of the editable files in `project` (default: the open one; none open: empty)
function glue.listFiles(project, limit)
  project = project and glue.findProject(project) or (project == nil and projectName_) or nil
  limit = limit or 5000
  local out = {}
  if not project then return out end
  local function walk(rel, depth)
    local dir = glue.PROJECTS .. "/" .. project .. (rel ~= "" and ("/" .. rel) or "")
    if not info(dir) then return end
    for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
      if #out >= limit then return end
      local sub = rel == "" and name or (rel .. "/" .. name)
      local i = safeRel(sub) and info(vpath(project, sub))
      if i and i.type == "directory" then
        if depth < MAX_DEPTH and not glue.SKIP_DIRS[name] then walk(sub, depth + 1) end
      elseif i and wantedFile(name) then
        out[#out + 1] = sub
      end
    end
  end
  walk("", 1)
  table.sort(out)
  return out
end

------------------------------------------------------------------ run a game --
-- The process handling lives in suite/runner.lua (standalone). Here: the project checks, then delegate.

local Runner = require("suite.runner")

glue.loveExe = Runner.loveExe

function glue.startGame(root, hot)
  local name, rel = glue.locate(root or "")
  if not name or rel ~= "" then return nil, "Only projects can be run" end
  if not glue.exists("main.lua", name) then return nil, name .. " has no main.lua yet" end
  local base = glue.editorRoot()
  return Runner.start(root, { saveReal = saveReal, isWindows = isWindows, shellQuote = shellQuote, hot = hot,
    agentDir = base and (base .. "/libs") or nil })
end

function glue.stopGame(job) return Runner.stop(job, isWindows) end

function glue.readLog(job) return Runner.readLog(job) end


return glue
