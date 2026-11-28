-- code/console.lua
-- The text of the console panel: a capped list of lines fed with raw output (stdout/stderr of the game
-- being run, or search results). PURE LUA. Lines that point at a Lua file (main.lua:12: ...) carry
-- `file` / `line` so the panel can jump to them; the traceback frames Errors.parse knows are the same.
--
--   local c = Console.new{ root = "C:/games/mygame", max = 2000 }
--   c:append(chunk)        -- any chunk: partial lines are kept until their newline arrives
--   c:add(text, kind, file, line)   -- one whole line (search results, Monolith's own messages)
--   c.lines[i] = { text, kind = "out" | "error" | "info", file = "main.lua"?, line = 12? }
--   c:nextJump(from, dir)  -> index of the next/previous line with a jump target, wrapping, or nil
--   c:clear()   c.version bumps on every change (so a view knows to redraw / follow)

local Errors = require((((...) or "code.console"):match("^(.*)%.[^.]+$") or "code") .. ".errors")

local Console = {}
Console.__index = Console

function Console.new(opts)
  opts = opts or {}
  return setmetatable({ lines = {}, partial = "", root = opts.root, max = opts.max or 2000, version = 0 }, Console)
end

-- "file:line" target of one line of text, or nil. Only real Lua files: [string "..."] / [C] frames are skipped.
function Console:target(text)
  local e = Errors.parse(text, { root = self.root }).entries[1]
  if not e or e.isChunk then return nil end
  local f = e.file
  if f:sub(1, 1) == "[" or not f:match("%.lua$") then return nil end
  return f, e.line
end

local function looksLikeError(text)
  local t = text:lower()
  return t:find("^error") or t:find("stack traceback") or t:find("attempt to ") or t:find("%.lua:%d+:") ~= nil
end

function Console:add(text, kind, file, line)
  if not file and (not kind or kind == "out") then file, line = self:target(text) end
  if not kind or kind == "out" then
    if file and looksLikeError(text) then kind = "error" else kind = "out" end
  end
  self.lines[#self.lines + 1] = { text = text, kind = kind, file = file, line = line }
  if #self.lines > self.max then
    local drop = #self.lines - self.max
    for i = 1, #self.lines - drop do self.lines[i] = self.lines[i + drop] end
    for i = #self.lines, #self.lines - drop + 1, -1 do self.lines[i] = nil end
  end
  self.version = self.version + 1
end

local ANSI = "\27%[[%d;]*%a"

function Console:append(chunk)
  if not chunk or chunk == "" then return end
  chunk = chunk:gsub(ANSI, ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  local text = self.partial .. chunk
  local pos = 1
  while true do
    local nl = text:find("\n", pos, true)
    if not nl then break end
    self:add((text:sub(pos, nl - 1):gsub("\t", "    ")))
    pos = nl + 1
  end
  self.partial = text:sub(pos)
  if #self.partial > 4000 then self:add(self.partial); self.partial = "" end   -- a runaway line without newline
end

-- flush a half-written last line (when the process has ended)
function Console:flush()
  if self.partial ~= "" then self:add((self.partial:gsub("\t", "    "))); self.partial = "" end
end

function Console:clear()
  self.lines, self.partial = {}, ""
  self.version = self.version + 1
end

function Console:nextJump(from, dir)
  local n = #self.lines
  if n == 0 then return nil end
  dir = dir or 1
  local i = from or (dir > 0 and 0 or n + 1)
  for _ = 1, n do
    i = (i - 1 + dir) % n + 1
    if self.lines[i].file then return i end
  end
  return nil
end

-- the first line that looks like the game's real error (for "jump to the failing line" after a crash)
function Console:firstError()
  for i, l in ipairs(self.lines) do if l.kind == "error" and l.file then return i end end
end

return Console
