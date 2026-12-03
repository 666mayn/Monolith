-- suite/explorer.lua
-- The Code tool's file explorer: a left sidebar like Godot's FileSystem dock / VS Code's Explorer.
--
--   EXPLORER
--   v MY-PROJECT              the open project (my_projects/<name>/): folders expand, click a file to open it.
--       v scripts             No project open? the projects themselves are listed: click one to open it.
--           player.lua
--       main.lua *            * = unsaved edits
--   v EXPORTS (UI EDITOR)     exports/ : what the UI editor's Ctrl+E / Ctrl+Shift+E wrote. Opens and edits like
--       v ui                  any other file ("exports:ui/main_menu.lua" internally, see suite/glue.lua).
--           main_menu.lua
--
-- Click a folder or a header to fold it, mouse wheel scrolls, drag the right edge to resize.
-- Files that are not text (images, fonts, sounds ...) are listed greyed out and are not opened.
-- The tree is cached and rebuilt by refresh(): the Code tool calls it about every 1.5s, when a project
-- changes and on enter, so files made by Save As or by the UI editor show up on their own.
--
-- Explorer.new{ theme, onOpen(path), onOpenProject(name), onNote(text), isModified(path)->bool,
--               activePath()->path|nil }

local glue = require("suite.glue")

local Explorer = {}
Explorer.__index = Explorer

local MAX_ROWS, MAX_DEPTH = 2000, 12
local MIN_W, MAX_W = 150, 640

function Explorer.new(opts)
  return setmetatable({
    open = true, width = nil, scroll = 0, hover = nil, dragging = false,
    expanded = {}, folded = {}, rows = {}, geom = nil,
    theme = opts.theme, onOpen = opts.onOpen, onOpenProject = opts.onOpenProject, onNote = opts.onNote,
    isModified = opts.isModified or function() return false end,
    activePath = opts.activePath or function() return nil end,
  }, Explorer)
end

------------------------------------------------------------------------ tree --

local function lower(a, b) return a:lower() < b:lower() end

local function shownDir(name) return name:sub(1, 1) ~= "." and not glue.SKIP_DIRS[name] end
local function shownFile(name) return name:sub(1, 1) ~= "." or name == ".gitignore" end

-- kind: "p" (open project), "x" (exports/), "t" (tools/), "d" (Monolith dev root)
local ROOTS = {
  p = { list = function(rel) return glue.listFolder(rel) end,  path = function(sub) return sub end },
  x = { list = function(rel) return glue.listExports(rel) end, path = function(sub) return glue.exportPath(sub) end },
  t = { list = function(rel) return glue.listTools(rel) end,   path = function(sub) return glue.toolPath(sub) end },
  d = { list = function(rel) return glue.listDev(rel) end,     path = function(sub) return glue.devPath(sub) end },
}

local function walk(self, rows, kind, rel, depth)
  local root = ROOTS[kind]
  local dirs, files = root.list(rel)
  table.sort(dirs, lower); table.sort(files, lower)
  for _, name in ipairs(dirs) do
    if #rows >= MAX_ROWS then return end
    if shownDir(name) then
      local sub = rel == "" and name or (rel .. "/" .. name)
      local key = kind .. ":" .. sub
      local isOpen = self.expanded[key] and true or false
      rows[#rows + 1] = { kind = "dir", depth = depth, label = name, key = key, open = isOpen }
      if isOpen and depth < MAX_DEPTH then walk(self, rows, kind, sub, depth + 1) end
    end
  end
  for _, name in ipairs(files) do
    if #rows >= MAX_ROWS then return end
    if shownFile(name) then
      local sub = rel == "" and name or (rel .. "/" .. name)
      rows[#rows + 1] = {
        kind = "file", depth = depth, label = name, text = glue.isTextFile(name),
        path = root.path(sub), ext = (name:match("%.([%w_]+)$") or ""):lower(),
      }
    end
  end
end

local function note(rows, depth, text) rows[#rows + 1] = { kind = "note", depth = depth, label = text } end

local function addSection(self, rows, key, label, kind, emptyText)
  local isOpen = not self.folded[key]
  rows[#rows + 1] = { kind = "section", key = key, label = label, open = isOpen }
  if isOpen then
    local before = #rows
    walk(self, rows, kind, "", 1)
    if #rows == before and emptyText then note(rows, 1, emptyText) end
  end
end

function Explorer:refresh()
  local rows = {}
  -- the open project, or the list of projects when none is open
  if glue.hasProject() then
    addSection(self, rows, "s:p", glue.projectName():upper(), "p", "empty - Ctrl+N, then Save As")
  else
    local key = "s:projects"
    local isOpen = not self.folded[key]
    rows[#rows + 1] = { kind = "section", key = key, label = "MY_PROJECTS", open = isOpen }
    if isOpen then
      local list = glue.listProjects()
      for _, name in ipairs(list) do rows[#rows + 1] = { kind = "project", depth = 1, label = name, name = name } end
      if #list == 0 then note(rows, 1, "no projects - Ctrl+Shift+N") end
    end
  end
  -- what the UI editor exported
  addSection(self, rows, "s:x", "EXPORTS (UI EDITOR)", "x", "nothing yet - Ctrl+E in the UI editor")
  -- user's custom tools/ bin (always available by default)
  addSection(self, rows, "s:t", "TOOLS", "t", "empty - custom tools in tools/")
  -- Monolith's own codebase (only when Options > Dev Mode > On)
  if glue.isDevMode() then
    addSection(self, rows, "s:d", "MONOLITH (DEV)", "d")
  end
  self.rows = rows
  self:clampScroll()
end

------------------------------------------------------------------- geometry --

local function rowH() return glue.host.lineHeight + 6 end

function Explorer:widthFor(total)
  local w = self.width or (glue.host.lineHeight * 15)
  return math.max(MIN_W, math.min(w, MAX_W, math.floor(total * 0.6)))
end

function Explorer:viewH()
  local g = self.geom
  return g and math.max(0, g[4] - rowH()) or 0
end

function Explorer:clampScroll()
  local maxScroll = math.max(0, #self.rows * rowH() - self:viewH())
  self.scroll = math.max(0, math.min(self.scroll, maxScroll))
end

function Explorer:contains(x, y)
  local g = self.geom
  return self.open and g ~= nil and x >= g[1] and x < g[1] + g[3] and y >= g[2] and y < g[2] + g[4]
end

local function onEdge(self, x, y)
  local g = self.geom
  return self.open and g ~= nil and y >= g[2] and y < g[2] + g[4] and x >= g[1] + g[3] - 4 and x <= g[1] + g[3] + 3
end

local function rowAt(self, x, y)
  local g = self.geom
  if not g or not self:contains(x, y) or y < g[2] + rowH() then return nil end
  return self.rows[math.floor((y - g[2] - rowH() + self.scroll) / rowH()) + 1]
end

------------------------------------------------------------------------ draw --

local EXT_COLOR = {
  lua = { 0.45, 0.65, 1.00, 1 }, json = { 0.95, 0.80, 0.35, 1 }, md = { 0.65, 0.70, 0.80, 1 },
  txt = { 0.65, 0.70, 0.80, 1 }, glsl = { 0.75, 0.55, 0.95, 1 }, png = { 0.75, 0.55, 0.95, 1 },
}

function Explorer:draw(d, x, y, w, h)
  local T, lh, rh = self.theme, glue.host.lineHeight, rowH()
  self.geom = { x, y, w, h }
  d.rect(x, y, w, h, T.panel)
  d.rect(x + w - 1, y, 1, h, T.line)
  d.text("EXPLORER", x + 10, y + (rh - lh) / 2, T.dim)

  local active = self.activePath()
  local indent = math.floor(lh * 0.8)
  d.clip(x, y + rh, w - 1, h - rh)
  local first = math.floor(self.scroll / rh) + 1
  local ry = y + rh - (self.scroll % rh)
  for i = first, #self.rows do
    if ry >= y + h then break end
    local r = self.rows[i]
    local tx = x + 8 + (r.depth or 0) * indent
    local ty = ry + (rh - lh) / 2
    local isActive = r.kind == "file" and r.path == active
    if isActive then d.rect(x, ry, w - 1, rh, T.menuSel)
    elseif self.hover == i and r.kind ~= "note" then d.rect(x, ry, w - 1, rh, T.menu) end
    if r.kind == "section" then
      d.rect(x, ry, w - 1, rh, self.hover == i and T.menu or T.bar)
      d.text((r.open and "v " or "> ") .. r.label, x + 8, ty, T.text)
    elseif r.kind == "dir" then
      d.text(r.open and "v" or ">", tx, ty, T.dim)
      d.text(r.label, tx + glue.textWidth("  "), ty, T.text)
    elseif r.kind == "file" then
      local col = EXT_COLOR[r.ext] or T.dim
      d.rect(tx + 2, ry + math.floor(rh / 2) - 3, 6, 6, r.text and col or T.dim)
      local label = r.label .. (self.isModified(r.path) and " *" or "")
      d.text(label, tx + glue.textWidth("  ") + 6, ty, (r.text or isActive) and T.text or T.dim)
    elseif r.kind == "project" then
      d.rect(tx + 2, ry + math.floor(rh / 2) - 3, 6, 6, T.accent or T.line)
      d.text(r.label, tx + glue.textWidth("  ") + 6, ty, T.text)
    else
      d.text(r.label, tx, ty, T.dim)
    end
    ry = ry + rh
  end
  d.unclip()

  local total, view = #self.rows * rh, h - rh
  if total > view then                                      -- scrollbar
    local bh = math.max(14, view * view / total)
    local by = y + rh + (view - bh) * (self.scroll / (total - view))
    d.rect(x + w - 5, by, 3, bh, T.line)
  end
end

------------------------------------------------------------------------ input --

local function toggle(self, key, set) set[key] = (not set[key]) or nil; self:refresh() end

-- returns true when the click belonged to the explorer
function Explorer:mousepressed(x, y, button)
  if not self.open then return false end
  if button == 1 and onEdge(self, x, y) then self.dragging = true; return true end
  if not self:contains(x, y) then return false end
  if button ~= 1 then return true end
  local r = rowAt(self, x, y)
  if not r then return true end
  if r.kind == "section" then toggle(self, r.key, self.folded)
  elseif r.kind == "dir" then toggle(self, r.key, self.expanded)
  elseif r.kind == "project" then if self.onOpenProject then self.onOpenProject(r.name) end; self:refresh()
  elseif r.kind == "file" then
    if r.text then if self.onOpen then self.onOpen(r.path) end
    elseif self.onNote then self.onNote(r.label .. " is not a text file - Monolith only edits text") end
  end
  return true
end

-- returns true while a resize drag is going on
function Explorer:mousemoved(x, y)
  if self.dragging and self.geom then
    self.width = math.max(MIN_W, math.min(MAX_W, x - self.geom[1]))
    return true
  end
  local r = rowAt(self, x, y)
  self.hover = nil
  if r then for i, row in ipairs(self.rows) do if row == r then self.hover = i; break end end end
  return false
end

function Explorer:mousereleased()
  local was = self.dragging
  self.dragging = false
  return was
end

function Explorer:wheel(dy)
  self.scroll = self.scroll - dy * rowH() * 3
  self:clampScroll()
end

return Explorer
