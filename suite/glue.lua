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
--   glue.root()  glue.listFiles()

local glue = {}
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

------------------------------------------------------------------------- font --

-- first one that exists wins; if none does the default (proportional) font is used and the
-- draw table falls back to placing every glyph on the character grid.
glue.FONTS = {
  "suite/fonts/mono.ttf",
  "ultimate_ui/fonts/font_player_sans_mono/PlayerSansMono8x13-Classic.ttf",
}
glue.DEFAULT_SIZE = 13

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
-- io.open on the real path. When running as `love .` the project root is love.filesystem.getSource().
-- (From a fused exe / .love file there is no real project folder: paths then fall back to the
-- save folder.) mtime comes from love.filesystem.getInfo, which stats the live file for anything
-- inside the project folder.

local rootDir   -- string, or false when there is no real project folder
function glue.root()
  if rootDir == nil then
    local src = love.filesystem.getSource()
    local f = src and io.open(src .. "/main.lua", "rb")
    if f then f:close(); rootDir = (src:gsub("\\", "/")):gsub("/+$", "") else rootDir = false end
  end
  return rootDir or nil
end

local function isAbsolute(p) return p:match("^/") or p:match("^%a:[/\\]") or p:match("^\\\\") end

function glue.realPath(path)
  if isAbsolute(path) then return path end
  local root = glue.root()
  return root and (root .. "/" .. path) or nil
end

-- the project-relative form of a path, or nil when it is outside the project
function glue.relPath(path)
  path = path:gsub("\\", "/")
  local root = glue.root()
  if not isAbsolute(path) then return (path:gsub("^%./", "")) end
  if root and path:sub(1, #root + 1) == root .. "/" then return path:sub(#root + 2) end
  return nil
end

local crlf = {}   -- paths that were CRLF on disk: written back the same way (Buffer works in LF)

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
    if not f then return nil, tostring(err) end
    f:write(text); f:close()
    return true
  end
  return love.filesystem.write(path, text)
end

function fs.mtime(path)
  local rel = glue.relPath(path)
  local info = rel and love.filesystem.getInfo(rel)
  return info and info.modtime or nil
end

-- project-relative paths of editable text files, for Ctrl+P
glue.TEXT_EXT = { lua = 1, md = 1, txt = 1, json = 1, glsl = 1, frag = 1, vert = 1, cfg = 1, toml = 1,
                  csv = 1, ini = 1, yml = 1, yaml = 1, bat = 1, sh = 1, py = 1, gitignore = 1 }
glue.SKIP_DIRS = { [".git"] = 1, node_modules = 1, build = 1, dist = 1, [".idea"] = 1, [".vscode"] = 1 }

function glue.listFiles(limit)
  limit = limit or 5000
  local out = {}
  local function walk(dir)
    for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
      if #out >= limit then return end
      local path = dir == "" and name or (dir .. "/" .. name)
      local info = love.filesystem.getInfo(path)
      if info and info.type == "directory" then
        if not glue.SKIP_DIRS[name] then walk(path) end
      elseif info then
        local ext = name:match("%.([%w_]+)$")
        if ext and glue.TEXT_EXT[ext:lower()] then out[#out + 1] = path end
      end
    end
  end
  walk("")
  table.sort(out)
  return out
end

return glue
