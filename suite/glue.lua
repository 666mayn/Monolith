-- suite/glue.lua
-- The LÖVE adapter the code editor asks for (see the contract at the top of code/view.lua and
-- code/workspace.lua): `host`, `draw`, `fs`, key modifiers, and a clip stack. The only file in the
-- editor stack that touches love.*.
--
--   glue.host   { lineHeight, charWidth, clipboardGet, clipboardSet, fs }   (metrics update in place)
--   glue.draw   { rect, text, line, frame, clip, unclip }
--   glue.fs     { read, write, mtime }   real files via io.open, so projects can be edited in place
--   glue.mods() -> { ctrl, alt, shift }  (cmd counts as ctrl on macOS)
--   glue.setFontSize(px) / glue.fontSize / glue.font
--   glue.setBaseClip(x, y, w, h | nil)   outer clip that d.clip / d.unclip never escape
--   glue.editorRoot()   the folder Monolith itself runs from (its fonts, ultimate_ui, ...)
--   glue.projectRoot()  the folder of the game being edited (falls back to editorRoot until one is opened)
--   glue.root()         alias of projectRoot (older callers)
--   glue.setProjectRoot(path) / glue.isProject(path) / glue.hasProject() / glue.projectName()
--   glue.recentProjects() / glue.rememberProject(path)
--   glue.listFiles()    glue.listFolder(rel)    glue.listDir(realPath)    glue.mkdirs(realPath)

local glue = {}
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

------------------------------------------------------------------------- font --

-- first one that exists wins; if none does the default (proportional) font is used and the
-- draw table falls back to placing every glyph on the character grid.
glue.FONTS = {
  "suite/fonts/boldpixels.ttf",
  "ultimate_ui/fonts/font_boldpixels/boldpixels.ttf",
  "suite/fonts/mono.ttf",
  "ultimate_ui/fonts/font_player_sans_mono/PlayerSansMono8x13-Classic.ttf",
}
glue.DEFAULT_SIZE = 16

local host = { lineHeight = 16, charWidth = 8 }
glue.host = host
glue.fontSize = glue.DEFAULT_SIZE
local font, monospaced, textDy = nil, true, 0

function glue.setFontSize(px)
  px = max(8, min(48, floor(px or glue.DEFAULT_SIZE)))
  local f
  for _, path in ipairs(glue.FONTS) do
    if love.filesystem.getInfo(path) then
      local ok, res = pcall(love.graphics.newFont, path, px, "mono")
      if ok then f = res; break end
    end
  end
  f = f or love.graphics.newFont(px)
  f:setFilter("nearest", "nearest")
  font = f
  monospaced = f:getWidth("i") == f:getWidth("M")
  host.charWidth = ceil(f:getWidth("M"))
  host.lineHeight = floor(f:getHeight() * 1.2 + 0.5)
  textDy = floor((host.lineHeight - f:getHeight()) / 2)
  glue.fontSize, glue.font = px, f
  return f
end

function glue.textWidth(s)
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

function draw.clip(x, y, w, h)
  local r = { x, y, w, h }
  if base then
    local x1, y1 = max(r[1], base[1]), max(r[2], base[2])
    local x2, y2 = min(r[1] + r[3], base[1] + base[3]), min(r[2] + r[4], base[2] + base[4])
    r = { x1, y1, max(0, x2 - x1), max(0, y2 - y1) }
  end
  applyScissor(r)
end

function draw.unclip() applyScissor(base) end

------------------------------------------------------------------------ input --

function glue.mods()
  local down = love.keyboard.isDown
  return {
    ctrl = down("lctrl", "rctrl", "lgui", "rgui"),
    alt = down("lalt", "ralt"),
    shift = down("lshift", "rshift"),
  }
end

host.clipboardGet = function() return love.system.getClipboardText() or "" end
host.clipboardSet = function(s) love.system.setClipboardText(s or "") end

------------------------------------------------------------------- filesystem --
-- love.filesystem can only WRITE inside the save folder, so project files are read/written with
-- io.open on the real path.
--
-- Two roots exist:
--   editorRoot   where Monolith itself lives (love.filesystem.getSource()). Its own assets
--                (fonts, ultimate_ui, ...) are always loaded from here through love.filesystem.
--   projectRoot  the game being edited. Every project-relative path ("main.lua", "maps/x.lua")
--                is resolved against it. Until a project is opened it IS the editorRoot, so
--                `love .` still edits Monolith in place.
-- From a fused exe / .love file there is no real editor folder: paths then fall back to the save
-- folder (unless a project has been opened). mtime comes from love.filesystem.getInfo when the
-- project is the editor folder (love.filesystem can see it); otherwise from a content signature.

local editorDir    -- string, or false when there is no real editor folder
function glue.editorRoot()
  if editorDir == nil then
    local src = love.filesystem.getSource()
    local f = src and io.open(src .. "/main.lua", "rb")
    if f then f:close(); editorDir = (src:gsub("\\", "/")):gsub("/+$", "") else editorDir = false end
  end
  return editorDir or nil
end

local projectDir   -- string (absolute, forward slashes, no trailing slash) or nil

function glue.projectRoot() return projectDir or glue.editorRoot() end
glue.root = glue.projectRoot

local function isAbsolute(p) return p:match("^/") or p:match("^%a:[/\\]") or p:match("^\\\\") end
glue.isAbsolute = isAbsolute

-- trim, drop surrounding quotes ("Copy as path" on Windows adds them), forward slashes, no trailing "/"
local function cleanPath(p)
  p = tostring(p or ""):match("^%s*\"?(.-)\"?%s*$")
  p = p:gsub("\\", "/"):gsub("/+$", "")
  return p
end

local function readable(path)
  local f = io.open(path, "rb")
  if f then f:close(); return true end
  return false
end

-- an absolute folder that holds a main.lua
function glue.isProject(path)
  path = cleanPath(path)
  return path ~= "" and isAbsolute(path) and readable(path .. "/main.lua") or false
end

-- true once a project OTHER than the editor's own folder is open
function glue.hasProject()
  return projectDir ~= nil and projectDir ~= glue.editorRoot()
end

function glue.projectName()
  local root = glue.projectRoot()
  return root and (root:match("([^/]+)$") or root) or "(save folder)"
end

function glue.realPath(path)
  if isAbsolute(path) then return path end
  local root = glue.projectRoot()
  return root and (root .. "/" .. path) or nil
end

-- the project-relative form of a path, or nil when it is outside the project
function glue.relPath(path)
  path = path:gsub("\\", "/")
  local root = glue.projectRoot()
  if not isAbsolute(path) then return (path:gsub("^%./", "")) end
  if root and path:sub(1, #root + 1) == root .. "/" then return path:sub(#root + 2) end
  return nil
end

local crlf = {}   -- paths that were CRLF on disk: written back the same way (Buffer works in LF)

local fileListCache   -- { t = os.time(), list = {...} } for external projects (listing shells out)

-- Make `path` the project. Returns true, or nil + a message that is fit for a toast.
function glue.setProjectRoot(path)
  path = cleanPath(path)
  if path == "" then return nil, "No folder given" end
  if not isAbsolute(path) then return nil, "Use an absolute path (C:/games/mygame or /home/me/mygame)" end
  if not readable(path .. "/main.lua") then return nil, "No main.lua in " .. path end
  projectDir = path
  crlf = {}                  -- line-ending memory is per path: stale across projects
  fileListCache = nil
  return true
end

local RECENT_FILE, RECENT_MAX = "recent_projects.txt", 8

-- most recent first; folders that no longer hold a main.lua are dropped
function glue.recentProjects()
  local out = {}
  local text = love.filesystem.read(RECENT_FILE)
  if type(text) == "string" then
    for line in text:gmatch("[^\r\n]+") do
      if glue.isProject(line) then out[#out + 1] = cleanPath(line) end
    end
  end
  return out
end

function glue.rememberProject(path)
  path = cleanPath(path)
  local list = { path }
  for _, p in ipairs(glue.recentProjects()) do
    if p ~= path and #list < RECENT_MAX then list[#list + 1] = p end
  end
  pcall(love.filesystem.write, RECENT_FILE, table.concat(list, "\n") .. "\n")
end

local fs = {}
glue.fs = fs
host.fs = fs

function fs.read(path)
  local real = glue.realPath(path)
  local text, err
  if real then
    local f
    f, err = io.open(real, "rb")
    if f then text = f:read("*a"); f:close() end
  else
    text, err = love.filesystem.read(path)
  end
  if not text then return nil, tostring(err or ("cannot read " .. path)) end
  crlf[path] = text:find("\r\n", 1, true) ~= nil or nil
  return text
end

function fs.write(path, text)
  if crlf[path] then text = text:gsub("\n", "\r\n") end
  local real = glue.realPath(path)
  if real then
    local f, err = io.open(real, "wb")
    if not f then
      -- most likely a folder that does not exist yet (Save As "scripts/new.lua"): make it and retry
      local dir = real:match("^(.*)[/\\][^/\\]*$")
      if dir and dir ~= "" and glue.mkdirs(dir) then f, err = io.open(real, "wb") end
    end
    if not f then return nil, tostring(err) end
    f:write(text); f:close()
    return true
  end
  return love.filesystem.write(path, text)
end

-- cheap content signature: length + 32-bit rolling hash (compared with ==, so a string is fine)
local function signature(text)
  local h, n = 0, #text
  for i = 1, n, 4096 do
    for _, b in ipairs({ text:byte(i, math.min(i + 4095, n)) }) do h = (h * 31 + b) % 4294967296 end
  end
  return n .. ":" .. h
end

function fs.mtime(path)
  local root = glue.projectRoot()
  if root and root ~= glue.editorRoot() then
    -- external project: love.filesystem cannot stat it, so poll the content instead
    local real = glue.realPath(path)
    local f = real and io.open(real, "rb")
    if not f then return nil end
    local text = f:read("*a"); f:close()
    return signature(text or "")
  end
  local rel = glue.relPath(path)
  local info = rel and love.filesystem.getInfo(rel)
  return info and info.modtime or nil
end

-- project-relative paths of editable text files, for Ctrl+P
glue.TEXT_EXT = { lua = 1, md = 1, txt = 1, json = 1, glsl = 1, frag = 1, vert = 1, cfg = 1, toml = 1,
                  csv = 1, ini = 1, yml = 1, yaml = 1, bat = 1, sh = 1, py = 1, gitignore = 1 }
glue.SKIP_DIRS = { [".git"] = 1, node_modules = 1, build = 1, dist = 1, [".idea"] = 1, [".vscode"] = 1 }

local function isWindows() return love.system and love.system.getOS and love.system.getOS() == "Windows" end

local function shellQuote(sv)
  if isWindows() then return '"' .. (sv:gsub('"', "")) .. '"' end
  return "'" .. (sv:gsub("'", "'\\''")) .. "'"
end

-- Directory listing of a REAL folder (love.filesystem cannot see folders outside the editor).
-- Returns dirs, files (names only). Shells out, so keep calls few. Empty lists on failure.
function glue.listDir(real)
  local dirs, files = {}, {}
  if isWindows() then
    local winPath = shellQuote((real:gsub("/", "\\")))
    local function run(flag, into)
      local h = io.popen("dir /b /a:" .. flag .. " " .. winPath .. " 2>nul")
      if not h then return end
      for line in h:lines() do
        line = line:gsub("\r$", "")
        if line ~= "" then into[#into + 1] = line end
      end
      h:close()
    end
    run("d", dirs); run("-d", files)
  else
    local h = io.popen("ls -1Ap " .. shellQuote(real) .. " 2>/dev/null")
    if h then
      for line in h:lines() do
        if line:sub(-1) == "/" then dirs[#dirs + 1] = line:sub(1, -2)
        elseif line ~= "" then files[#files + 1] = line end
      end
      h:close()
    end
  end
  return dirs, files
end

-- make a REAL folder (and its parents) if it is missing. Returns true when it exists afterwards.
function glue.mkdirs(real)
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

-- one folder of the PROJECT (project-relative, "" = the root): returns dirs, files (names only)
function glue.listFolder(rel)
  rel = (rel or ""):gsub("\\", "/"):gsub("/+$", "")
  local root = glue.projectRoot()
  if root and root ~= glue.editorRoot() then
    return glue.listDir(rel == "" and root or (root .. "/" .. rel))
  end
  local dirs, files = {}, {}
  for _, name in ipairs(love.filesystem.getDirectoryItems(rel)) do
    local info = love.filesystem.getInfo(rel == "" and name or (rel .. "/" .. name))
    if info and info.type == "directory" then dirs[#dirs + 1] = name else files[#files + 1] = name end
  end
  return dirs, files
end

local function wantedFile(name)
  local ext = name:match("%.([%w_]+)$")
  return ext and glue.TEXT_EXT[ext:lower()]
end

local MAX_DEPTH = 10
local function listExternal(root, limit)
  local out = {}
  local function walk(rel, depth)
    local dirs, files = glue.listDir(rel == "" and root or (root .. "/" .. rel))
    for _, name in ipairs(files) do
      if #out >= limit then return end
      if wantedFile(name) then out[#out + 1] = rel == "" and name or (rel .. "/" .. name) end
    end
    if depth >= MAX_DEPTH then return end
    for _, name in ipairs(dirs) do
      if #out >= limit then return end
      if not glue.SKIP_DIRS[name] then walk(rel == "" and name or (rel .. "/" .. name), depth + 1) end
    end
  end
  walk("", 1)
  table.sort(out)
  return out
end

function glue.listFiles(limit)
  limit = limit or 5000
  local root = glue.projectRoot()
  if root and root ~= glue.editorRoot() then
    -- external project: listing shells out per folder, so reuse a recent result (3 s)
    local now = os.time()
    if fileListCache and now - fileListCache.t < 3 then return fileListCache.list end
    local list = listExternal(root, limit)
    fileListCache = { t = now, list = list }
    return list
  end
  local out = {}
  local function walk(dir)
    for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
      if #out >= limit then return end
      local path = dir == "" and name or (dir .. "/" .. name)
      local info = love.filesystem.getInfo(path)
      if info and info.type == "directory" then
        if not glue.SKIP_DIRS[name] then walk(path) end
      elseif info and wantedFile(name) then
        out[#out + 1] = path
      end
    end
  end
  walk("")
  table.sort(out)
  return out
end

return glue
