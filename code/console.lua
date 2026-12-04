local Errors = require((((...) or "code.console"):match("^(.*)%.[^.]+$") or "code") .. ".errors")

local Console = {}
Console.__index = Console

function Console.new(opts)
  opts = opts or {}
  return setmetatable({ lines = {}, partial = "", root = opts.root, max = opts.max or 2000, version = 0 }, Console)
end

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

function Console:firstError()
  for i, l in ipairs(self.lines) do if l.kind == "error" and l.file then return i end end
end

return Console
