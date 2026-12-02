-- code/workspace.lua
-- Open files as tabs: open / save / close, reload when changed on disk, live syntax check,
-- and "jump to the file:line an error message points at". PURE LUA over an injected `fs`.
--
--   host = CodeView's host table, plus:
--   host.fs.read(path)        -> text | nil, err
--   host.fs.write(path, text) -> true | nil, err
--   host.fs.mtime(path)       -> number | nil        (optional; enables checkExternal)
--
-- NOTE for the real glue: love.filesystem can only write inside the save folder. To edit real
-- project files, implement fs with io.open on the project's real path (love.filesystem.getSource()
-- when running from a folder) or with the nativefs library.

local BASE = ((...) or ""):match("^(.*%.)[^.]+$") or ""
local Buffer = require(BASE .. "buffer")
local CodeView = require(BASE .. "view")
local Errors = require(BASE .. "errors")

local unpack = unpack or table.unpack   -- LuaJIT / 5.1 vs 5.2+

local Workspace = {}
Workspace.__index = Workspace

function Workspace.new(host, opts)
  opts = opts or {}
  return setmetatable({
    host = host, docs = {}, active = nil,
    rect = { 0, 0, 800, 600 },
    root = opts.root,                -- project root, used to shorten paths in error messages
    indent = opts.indent,
    onCommand = opts.onCommand,
    untitledCount = 0,
  }, Workspace)
end

local function baseName(path) return path:match("([^/\\]+)$") or path end

function Workspace:_newDoc(path, text)
  local buffer = Buffer.new(text or "", { indent = self.indent })
  local doc = { path = path, buffer = buffer }
  doc.view = CodeView.new(buffer, self.host, { onCommand = function(cmd)
    if cmd == "save" then self:save(doc) end
    if self.onCommand then self.onCommand(cmd, doc) end
  end })
  doc.view:setRect(unpack(self.rect))
  if path and self.host.fs.mtime then doc.mtime = self.host.fs.mtime(path) end
  self.docs[#self.docs + 1] = doc
  self.active = doc
  return doc
end

function Workspace:setRect(x, y, w, h)
  self.rect = { x, y, w, h }
  for _, d in ipairs(self.docs) do d.view:setRect(x, y, w, h) end
end

function Workspace:find(path)
  for _, d in ipairs(self.docs) do if d.path == path then return d end end
end

function Workspace:open(path)
  local existing = self:find(path)
  if existing then self.active = existing; return existing end
  local text, err = self.host.fs.read(path)
  if not text then return nil, err or ("cannot read " .. path) end
  local doc = self:_newDoc(path, text)
  self:lint(doc)
  return doc
end

function Workspace:newFile(text)
  self.untitledCount = self.untitledCount + 1
  local doc = self:_newDoc(nil, text or "")
  doc.title = "untitled" .. (self.untitledCount > 1 and self.untitledCount or "")
  return doc
end

function Workspace:name(doc) return doc.path and baseName(doc.path) or doc.title end

function Workspace:save(doc, newPath)
  doc = doc or self.active
  if not doc then return nil, "no document" end
  local path = newPath or doc.path
  if type(path) ~= "string" or path == "" then return nil, "no path: save as ..." end
  -- the document only takes the new path once the write has worked: a failed Save As leaves it exactly as it was
  local ok, err = self.host.fs.write(path, doc.buffer:getText())
  if not ok then return nil, err or "write failed" end
  doc.path = path
  doc.buffer:markSaved()
  if self.host.fs.mtime then doc.mtime = self.host.fs.mtime(path) end
  self:lint(doc)
  return true
end

function Workspace:saveAll()
  local n, failed = 0, 0
  for _, d in ipairs(self.docs) do
    if d.path and d.buffer:isModified() then
      if self:save(d) then n = n + 1 else failed = failed + 1 end
    end
  end
  return n, failed
end

-- false + "modified" when there are unsaved changes (unless force)
function Workspace:close(doc, force)
  doc = doc or self.active
  if doc.buffer:isModified() and not force then return false, "modified" end
  for i, d in ipairs(self.docs) do
    if d == doc then
      table.remove(self.docs, i)
      if self.active == doc then self.active = self.docs[math.min(i, #self.docs)] end   -- nil when none left
      return true
    end
  end
  return false, "not open"
end

function Workspace:tabs()
  local out = {}
  for i, d in ipairs(self.docs) do
    out[i] = { name = self:name(d), modified = d.buffer:isModified(), active = (d == self.active), doc = d }
  end
  return out
end

-- Poll for files changed outside the editor (e.g. an AI tool or VS Code saved them).
-- Unmodified buffers are reloaded as one undoable edit; modified ones are reported as conflicts.
-- Returns a list of { doc = , result = "reloaded" | "conflict" }.
function Workspace:checkExternal()
  local out = {}
  local fs = self.host.fs
  if not fs.mtime then return out end
  for _, d in ipairs(self.docs) do
    if d.path then
      local m = fs.mtime(d.path)
      if m and d.mtime and m ~= d.mtime then
        d.mtime = m
        if d.buffer:isModified() then
          out[#out + 1] = { doc = d, result = "conflict" }
        else
          local text = fs.read(d.path)
          if text and text ~= d.buffer:getText() then
            local line = d.buffer.cl
            d.buffer:setTextUndoable(text)
            d.view:gotoLine(line)
            self:lint(d)
            out[#out + 1] = { doc = d, result = "reloaded" }
          end
        end
      end
    end
  end
  return out
end

-- syntax-check a Lua doc and mark the offending line. Returns ok, entry
function Workspace:lint(doc)
  doc = doc or self.active
  if not doc or (doc.path and not doc.path:match("%.lua$")) then
    if doc then doc.view:setMarkers({}) end
    return true
  end
  local ok, entry = Errors.syntaxCheck(doc.buffer:getText(), doc.path and baseName(doc.path) or doc.title, { root = self.root })
  if ok then doc.view:setMarkers({}); doc.error = nil; return true end
  doc.error = entry
  doc.view:setMarkers({ { line = entry.line, kind = "error", message = entry.message } })
  return false, entry
end

-- Paste an error / traceback; opens the file it points at and puts the cursor on the line.
-- `resolve(file)` (optional) maps an error's file name to a path the fs can read.
function Workspace:showError(text, resolve)
  local r = Errors.parse(text, { root = self.root })
  local e = r.primary
  if not e or e.isChunk then return nil, "no file:line found" end
  local path = resolve and resolve(e.file) or e.file
  local doc, err = self:open(path)
  if not doc then return nil, err end
  doc.view:gotoLine(e.line)
  doc.view:setMarkers({ { line = e.line, kind = "error", message = e.message } })
  return doc, e
end

return Workspace
