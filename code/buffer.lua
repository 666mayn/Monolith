-- code/buffer.lua
-- Multi-line text buffer: cursor, selection, undo/redo, auto-indent, comments, find/replace.
-- PURE LUA. No LÖVE, no UI, no I/O. Runs under LuaJIT (LÖVE 11) and plain Lua 5.1-5.4.
--
-- Positions are (line, col): line is 1-based, col is the number of BYTES before the cursor
-- on that line (0 = start of line, #line = end). Cursor movement and deletion step over
-- whole UTF-8 characters, so you can never split one.
--
--   local b = Buffer.new("local x = 1")
--   b:setCursor(1, 0); b:typeChar("-"); b:undo(); b:getText()
--   b:listen(function(firstChangedLine) ... end)   -- the view uses this to invalidate its lexer cache

local Buffer = {}
Buffer.__index = Buffer

local floor, min, max = math.floor, math.min, math.max

---------------------------------------------------------------- helpers --

local function splitLines(text)
  text = text:gsub("\r\n", "\n")
  text = text:gsub("\r", "\n")
  local out, n, pos = {}, 0, 1
  while true do
    local i = text:find("\n", pos, true)
    n = n + 1
    if not i then out[n] = text:sub(pos); break end
    out[n] = text:sub(pos, i - 1)
    pos = i + 1
  end
  return out
end
Buffer.splitLines = splitLines

local function clamp(v, lo, hi) return v < lo and lo or (v > hi and hi or v) end

local function cmp(l1, c1, l2, c2)
  if l1 ~= l2 then return l1 < l2 and -1 or 1 end
  if c1 ~= c2 then return c1 < c2 and -1 or 1 end
  return 0
end

-- where the cursor ends up after inserting `text` at (l, c)
local function advance(l, c, text)
  local parts = splitLines(text)
  if #parts == 1 then return l, c + #parts[1] end
  return l + #parts - 1, #parts[#parts]
end

local function isCont(b) return b and b >= 0x80 and b < 0xC0 end

local function prevChar(line, col)
  if col <= 0 then return 0 end
  col = col - 1
  while col > 0 and isCont(line:byte(col + 1)) do col = col - 1 end
  return col
end

local function nextChar(line, col)
  if col >= #line then return #line end
  col = col + 1
  while col < #line and isCont(line:byte(col + 1)) do col = col + 1 end
  return col
end

local function charClass(b)
  if not b then return "none" end
  if b == 32 or b == 9 then return "space" end
  if (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95 or b >= 128 then
    return "word"
  end
  return "punct"
end

local function startsWithCloser(text)
  return text:match("^%s*end%f[^%w_]") ~= nil or text:match("^%s*else%f[^%w_]") ~= nil
    or text:match("^%s*until%f[^%w_]") ~= nil or text:match("^%s*[%}%)%]]") ~= nil
end

-- does this line (up to the cursor) open an indented block?
local function opensBlock(code)
  code = code:gsub("%s*%-%-[^\"']*$", "")
  code = code:gsub("%s+$", "")
  if code:match("%f[%w_]then$") or code:match("%f[%w_]do$") or code:match("%f[%w_]else$")
    or code:match("%f[%w_]repeat$") or code:match("[%{%(%[]$") then
    return true
  end
  if code:match("%f[%w_]function%s*[%w_%.:]*%s*%b()$") then return true end
  return false
end

------------------------------------------------------------------- new --

-- most text the undo history may hold per buffer (see Buffer:_edit)
Buffer.UNDO_MAX_BYTES = 16 * 1024 * 1024

function Buffer.new(text, opts)
  opts = opts or {}
  return setmetatable({
    lines = splitLines(text or ""),
    cl = 1, cc = 0, goal = 0,         -- cursor (+ remembered column for up/down)
    al = nil, ac = nil,               -- selection anchor, nil = no selection
    unit = opts.indent or "    ",     -- one indent level ("\t" works too)
    undoStack = {}, redoStack = {}, undoBytes = 0,   -- undoBytes: text held by undoStack (see UNDO_MAX_BYTES)
    groupCounter = 0, openGroup = nil, noMerge = true, savedGroup = 0,
    version = 0, listeners = {},
  }, Buffer)
end

function Buffer:listen(fn) self.listeners[#self.listeners + 1] = fn end

function Buffer:getText() return table.concat(self.lines, "\n") end
function Buffer:lineCount() return #self.lines end
function Buffer:getLine(n) return self.lines[n] end

-- Replace everything and FORGET history (use for "open file").
function Buffer:setText(text)
  self.lines = splitLines(text or "")
  self.cl, self.cc, self.goal, self.al, self.ac = 1, 0, 0, nil, nil
  self.undoStack, self.redoStack, self.undoBytes = {}, {}, 0
  self.openGroup, self.noMerge, self.savedGroup = nil, true, 0
  self.version = self.version + 1
  for _, fn in ipairs(self.listeners) do fn(1) end
end

-- Replace everything as ONE undoable edit (use for "file changed on disk, reload").
function Buffer:setTextUndoable(text)
  local last = #self.lines
  self:_edit(1, 0, last, #self.lines[last], text or "", "reload")
  self:_setCursorRaw(1, 0)
  self:_setAfter()
  self:markSaved()
end

---------------------------------------------------------- low level edit --

function Buffer:rangeText(l1, c1, l2, c2)
  local lines = self.lines
  if l1 == l2 then return lines[l1]:sub(c1 + 1, c2) end
  local t = { lines[l1]:sub(c1 + 1) }
  for i = l1 + 1, l2 - 1 do t[#t + 1] = lines[i] end
  t[#t + 1] = lines[l2]:sub(1, c2)
  return table.concat(t, "\n")
end

-- Replace the range with text. No history, no cursor. Returns the end position of the new text.
function Buffer:_raw(l1, c1, l2, c2, text)
  local lines = self.lines
  local prefix, suffix = lines[l1]:sub(1, c1), lines[l2]:sub(c2 + 1)
  local ins = splitLines(text)
  local block
  if #ins == 1 then
    block = { prefix .. ins[1] .. suffix }
  else
    block = { prefix .. ins[1] }
    for i = 2, #ins - 1 do block[i] = ins[i] end
    block[#ins] = ins[#ins] .. suffix
  end
  local n = #lines
  local delta = #block - (l2 - l1 + 1)
  if delta > 0 then
    for i = n, l2 + 1, -1 do lines[i + delta] = lines[i] end
  elseif delta < 0 then
    for i = l2 + 1, n do lines[i + delta] = lines[i] end
    for i = n + delta + 1, n do lines[i] = nil end
  end
  for i = 1, #block do lines[l1 + i - 1] = block[i] end
  self.version = self.version + 1
  for _, fn in ipairs(self.listeners) do fn(l1) end
  local el = l1 + #ins - 1
  return el, (#ins == 1) and (c1 + #ins[1]) or #ins[#ins]
end

function Buffer:_cursorState()
  return { l = self.cl, c = self.cc, al = self.al, ac = self.ac }
end

function Buffer:_restoreCursor(s)
  self.cl, self.cc, self.al, self.ac = s.l, s.c, s.al, s.ac
  self.goal = s.c
  self.noMerge = true
end

-- set cursor without touching undo merging or selection (internal)
function Buffer:_setCursorRaw(l, c, keepAnchor)
  l = clamp(l, 1, #self.lines)
  c = clamp(c, 0, #self.lines[l])
  self.cl, self.cc, self.goal = l, c, c
  if not keepAnchor then self.al, self.ac = nil, nil end
end

function Buffer:_setAfter()
  local top = self.undoStack[#self.undoStack]
  if top then top.after = self:_cursorState() end
end

function Buffer:_gid(kind, text)
  if self.openGroup then return self.openGroup end
  local top = self.undoStack[#self.undoStack]
  if kind and top and not self.noMerge and top.kind == kind and not self.al
    and top.after and top.after.l == self.cl and top.after.c == self.cc then
    if kind == "typing" then
      local newC, lastC = charClass(text:byte(1)), charClass(top.new:byte(-1))
      -- same kind of character merges; so does a space after a word ("hello " is one step)
      if not text:find("\n", 1, true) and (newC == lastC or (newC == "space" and lastC == "word")) then
        return top.group
      end
    elseif kind == "backspace" or kind == "delete" then
      return top.group
    end
  end
  self.groupCounter = self.groupCounter + 1
  return self.groupCounter
end

-- Patch-4: keep the undo history inside its caps (5000 steps, UNDO_MAX_BYTES of text) by dropping the OLDEST WHOLE GROUP at a
-- time. Dropping single entries could cut a grouped edit in half, so one Ctrl+Z would revert only part of it. The newest group
-- is never dropped (so the last edit is always undoable, even when that one group alone is over a cap).
Buffer.UNDO_MAX_STEPS = 5000
function Buffer:_trimUndo()
  local st = self.undoStack
  while #st > 1 and (#st > Buffer.UNDO_MAX_STEPS or self.undoBytes > Buffer.UNDO_MAX_BYTES) do
    local gid = st[1].group
    if st[#st].group == gid then return end              -- only the newest group is left
    while st[1] and st[1].group == gid do
      local gone = table.remove(st, 1)
      self.undoBytes = self.undoBytes - #gone.old - #gone.new
    end
  end
end

-- THE edit primitive: replace the range, record history, put the cursor after the new text.
function Buffer:_edit(l1, c1, l2, c2, text, kind)
  local old = self:rangeText(l1, c1, l2, c2)
  if old == "" and text == "" then return l1, c1 end
  local entry = { l1 = l1, c1 = c1, old = old, new = text, kind = kind, before = self:_cursorState() }
  entry.group = self:_gid(kind, text)
  local el, ec = self:_raw(l1, c1, l2, c2, text)
  self.al, self.ac = nil, nil
  self.cl, self.cc, self.goal = el, ec, ec
  entry.after = self:_cursorState()
  local st = self.undoStack
  st[#st + 1] = entry
  self.undoBytes = self.undoBytes + #old + #text
  self.redoStack = {}
  self.noMerge = false
  self:_trimUndo()
  return el, ec
end

function Buffer:beginGroup()
  if self.openGroupDepth then
    self.openGroupDepth = self.openGroupDepth + 1
    return
  end
  self.openGroupDepth = 1
  self.groupCounter = self.groupCounter + 1
  self.openGroup = self.groupCounter
  self.noMerge = true
end

function Buffer:endGroup()
  if not self.openGroupDepth then return end
  self.openGroupDepth = self.openGroupDepth - 1
  if self.openGroupDepth <= 0 then
    self.openGroupDepth, self.openGroup = nil, nil
    self.noMerge = true
  end
end

----------------------------------------------------------- undo / redo --

function Buffer:undo()
  local st = self.undoStack
  local top = st[#st]
  if not top then return false end
  local gid, first = top.group, nil
  while true do
    local e = st[#st]
    if not e or e.group ~= gid then break end
    st[#st] = nil
    self.undoBytes = self.undoBytes - #e.old - #e.new
    local el, ec = advance(e.l1, e.c1, e.new)
    self:_raw(e.l1, e.c1, el, ec, e.old)
    self.redoStack[#self.redoStack + 1] = e
    first = e
  end
  self:_restoreCursor(first.before)
  return true
end

function Buffer:redo()
  local rs = self.redoStack
  local top = rs[#rs]
  if not top then return false end
  local gid, last = top.group, nil
  while true do
    local e = rs[#rs]
    if not e or e.group ~= gid then break end
    rs[#rs] = nil
    local el, ec = advance(e.l1, e.c1, e.old)
    self:_raw(e.l1, e.c1, el, ec, e.new)
    self.undoStack[#self.undoStack + 1] = e
    self.undoBytes = self.undoBytes + #e.old + #e.new
    last = e
  end
  self:_restoreCursor(last.after)
  return true
end

function Buffer:markSaved()
  local top = self.undoStack[#self.undoStack]
  self.savedGroup = top and top.group or 0
  self.noMerge = true
end

function Buffer:isModified()
  local top = self.undoStack[#self.undoStack]
  return (top and top.group or 0) ~= self.savedGroup
end

------------------------------------------------------- cursor / selection --

-- returns l1, c1, l2, c2 (ordered) or nil when nothing is selected
function Buffer:selection()
  if not self.al or (self.al == self.cl and self.ac == self.cc) then return nil end
  if cmp(self.al, self.ac, self.cl, self.cc) <= 0 then return self.al, self.ac, self.cl, self.cc end
  return self.cl, self.cc, self.al, self.ac
end

function Buffer:selectedText()
  local l1, c1, l2, c2 = self:selection()
  if not l1 then return "" end
  return self:rangeText(l1, c1, l2, c2)
end

function Buffer:setCursor(l, c, extend, keepGoal)
  l = clamp(l, 1, #self.lines)
  local line = self.lines[l]
  c = clamp(c, 0, #line)
  while c > 0 and c < #line and isCont(line:byte(c + 1)) do c = c - 1 end
  if extend then
    if not self.al then self.al, self.ac = self.cl, self.cc end
  else
    self.al, self.ac = nil, nil
  end
  self.cl, self.cc = l, c
  if not keepGoal then self.goal = c end
  self.noMerge = true
end

function Buffer:selectAll()
  self.al, self.ac = 1, 0
  self.cl, self.cc = #self.lines, #self.lines[#self.lines]
  self.goal = self.cc
  self.noMerge = true
end

function Buffer:selectLine(l)
  l = l or self.cl
  self.al, self.ac = l, 0
  if l < #self.lines then self.cl, self.cc = l + 1, 0 else self.cl, self.cc = l, #self.lines[l] end
  self.goal = self.cc
  self.noMerge = true
end

function Buffer:wordBounds(l, c)
  local line = self.lines[l]
  local b = line:byte(c + 1) or line:byte(c)
  local cls = charClass(b)
  local s, e = c, c
  if not line:byte(c + 1) then s = c - 1 else s = c end
  if s < 0 then s = 0 end
  while s > 0 and charClass(line:byte(s)) == cls do s = s - 1 end
  e = c
  while e < #line and charClass(line:byte(e + 1)) == cls do e = e + 1 end
  return s, e
end

function Buffer:selectWord()
  local s, e = self:wordBounds(self.cl, self.cc)
  self.al, self.ac = self.cl, s
  self.cl, self.cc, self.goal = self.cl, e, e
  self.noMerge = true
end

function Buffer:moveLeft(extend)
  local sl, sc = self:selection()
  if sl and not extend then return self:setCursor(sl, sc) end
  if self.cc > 0 then
    self:setCursor(self.cl, prevChar(self.lines[self.cl], self.cc), extend)
  elseif self.cl > 1 then
    self:setCursor(self.cl - 1, #self.lines[self.cl - 1], extend)
  end
end

function Buffer:moveRight(extend)
  local sl, _, el, ec = self:selection()
  if sl and not extend then return self:setCursor(el, ec) end
  local line = self.lines[self.cl]
  if self.cc < #line then
    self:setCursor(self.cl, nextChar(line, self.cc), extend)
  elseif self.cl < #self.lines then
    self:setCursor(self.cl + 1, 0, extend)
  end
end

function Buffer:moveUp(extend, n)
  n = n or 1
  if self.cl - n >= 1 then self:setCursor(self.cl - n, self.goal, extend, true)
  else self:setCursor(1, 0, extend) end
end

function Buffer:moveDown(extend, n)
  n = n or 1
  if self.cl + n <= #self.lines then self:setCursor(self.cl + n, self.goal, extend, true)
  else self:setCursor(#self.lines, #self.lines[#self.lines], extend) end
end

function Buffer:wordLeftPos(l, c)
  local line = self.lines[l]
  if c == 0 then
    if l > 1 then return l - 1, #self.lines[l - 1] end
    return l, 0
  end
  while c > 0 and charClass(line:byte(c)) == "space" do c = c - 1 end
  if c > 0 then
    local cls = charClass(line:byte(c))
    while c > 0 and charClass(line:byte(c)) == cls do c = c - 1 end
  end
  return l, c
end

function Buffer:wordRightPos(l, c)
  local line = self.lines[l]
  if c >= #line then
    if l < #self.lines then return l + 1, 0 end
    return l, #line
  end
  local cls = charClass(line:byte(c + 1))
  if cls ~= "space" then
    while c < #line and charClass(line:byte(c + 1)) == cls do c = c + 1 end
  end
  while c < #line and charClass(line:byte(c + 1)) == "space" do c = c + 1 end
  return l, c
end

function Buffer:wordLeft(extend)
  local l, c = self:wordLeftPos(self.cl, self.cc)
  self:setCursor(l, c, extend)
end

function Buffer:wordRight(extend)
  local l, c = self:wordRightPos(self.cl, self.cc)
  self:setCursor(l, c, extend)
end

-- smart Home: first press goes to the first non-blank, second to column 0
function Buffer:home(extend)
  local first = #self.lines[self.cl]:match("^%s*")
  self:setCursor(self.cl, (self.cc ~= first) and first or 0, extend)
end
function Buffer:endKey(extend) self:setCursor(self.cl, #self.lines[self.cl], extend) end
function Buffer:docStart(extend) self:setCursor(1, 0, extend) end
function Buffer:docEnd(extend) self:setCursor(#self.lines, #self.lines[#self.lines], extend) end

-------------------------------------------------------------------- edits --

function Buffer:deleteSelection()
  local l1, c1, l2, c2 = self:selection()
  if not l1 then return false end
  self:_edit(l1, c1, l2, c2, "", "cut")
  return true
end

function Buffer:insert(text, kind)
  if text == "" then return self:deleteSelection() end
  local l1, c1, l2, c2 = self:selection()
  local hasSel = l1 ~= nil
  if not hasSel then l1, c1, l2, c2 = self.cl, self.cc, self.cl, self.cc end
  if not kind then
    if hasSel then kind = "replace"
    elseif #text <= 4 and not text:find("\n", 1, true) and nextChar(text, 0) == #text then kind = "typing"
    else kind = "paste" end
  end
  self:_edit(l1, c1, l2, c2, text, kind)
end

-- a character the user typed. Plain characters coalesce into one undo step per "word";
-- a lone closing bracket also triggers an electric re-indent (as one undo step).
function Buffer:typeChar(t)
  if not t:match("^[%}%)%]]$") then return self:insert(t) end
  self:beginGroup()
  self:insert(t, "typing")
  if self.lines[self.cl]:match("^%s*[%}%)%]]$") then self:reindentLine(self.cl) end
  self:endGroup()
end

function Buffer:backspace()
  if self:selection() then return self:deleteSelection() end
  local line = self.lines[self.cl]
  if self.cc > 0 then
    local from
    local w = #self.unit
    if line:sub(1, self.cc):match("^ +$") and self.unit:sub(1, 1) == " " then
      from = floor((self.cc - 1) / w) * w   -- delete back to the previous indent stop
    else
      from = prevChar(line, self.cc)
    end
    self:_edit(self.cl, from, self.cl, self.cc, "", "backspace")
  elseif self.cl > 1 then
    self:_edit(self.cl - 1, #self.lines[self.cl - 1], self.cl, 0, "", "backspace")
  end
end

function Buffer:delete()
  if self:selection() then return self:deleteSelection() end
  local line = self.lines[self.cl]
  if self.cc < #line then
    self:_edit(self.cl, self.cc, self.cl, nextChar(line, self.cc), "", "delete")
  elseif self.cl < #self.lines then
    self:_edit(self.cl, #line, self.cl + 1, 0, "", "delete")
  end
end

function Buffer:deleteWordLeft()
  if self:selection() then return self:deleteSelection() end
  local l, c = self:wordLeftPos(self.cl, self.cc)
  self:_edit(l, c, self.cl, self.cc, "", "cut")
end

function Buffer:deleteWordRight()
  if self:selection() then return self:deleteSelection() end
  local l, c = self:wordRightPos(self.cl, self.cc)
  self:_edit(self.cl, self.cc, l, c, "", "cut")
end

function Buffer:deleteLine()
  local l, c = self.cl, self.cc
  local n = #self.lines
  if n == 1 then
    self:_edit(1, 0, 1, #self.lines[1], "", "cut")
  elseif l < n then
    self:_edit(l, 0, l + 1, 0, "", "cut")
  else
    self:_edit(l - 1, #self.lines[l - 1], l, #self.lines[l], "", "cut")
  end
  self:_setCursorRaw(min(l, #self.lines), c)
  self:_setAfter()
end

-- indentation a line SHOULD have, judged from the nearest non-blank line above
function Buffer:desiredIndent(n)
  local p = n - 1
  while p >= 1 and self.lines[p]:match("^%s*$") do p = p - 1 end
  if p < 1 then return "" end
  local prev = self.lines[p]
  local want = prev:match("^%s*")
  if opensBlock(prev) then want = want .. self.unit end
  if startsWithCloser(self.lines[n]) then
    if want:sub(-#self.unit) == self.unit then
      want = want:sub(1, #want - #self.unit)
    elseif want:sub(-1) == "\t" then
      want = want:sub(1, -2)
    else
      local k = 0
      while k < #self.unit and want:sub(-1) == " " do want = want:sub(1, -2); k = k + 1 end
    end
  end
  return want
end

function Buffer:reindentLine(n)
  local line = self.lines[n]
  local ws = line:match("^%s*")
  local want = self:desiredIndent(n)
  if ws == want then return end
  local cl, cc = self.cl, self.cc
  self:_edit(n, 0, n, #ws, want, "indent")
  if cl == n then
    self:_setCursorRaw(n, (cc >= #ws) and (cc + #want - #ws) or #want)
  else
    self:_setCursorRaw(cl, cc)
  end
  self:_setAfter()
end

function Buffer:newline()
  self:beginGroup()
  if self:selection() then self:deleteSelection() end
  local line = self.lines[self.cl]
  if startsWithCloser(line:sub(1, self.cc)) then
    self:reindentLine(self.cl)
    line = self.lines[self.cl]
  end
  local before, after = line:sub(1, self.cc), line:sub(self.cc + 1)
  local ws = before:match("^%s*")
  if #ws > #before then ws = before end
  if opensBlock(before) then
    if startsWithCloser(after) then
      local el = select(1, self:_edit(self.cl, self.cc, self.cl, self.cc,
        "\n" .. ws .. self.unit .. "\n" .. ws, "newline"))
      self:_setCursorRaw(el - 1, #ws + #self.unit)
      self:_setAfter()
    else
      self:_edit(self.cl, self.cc, self.cl, self.cc, "\n" .. ws .. self.unit, "newline")
    end
  else
    self:_edit(self.cl, self.cc, self.cl, self.cc, "\n" .. ws, "newline")
  end
  self:endGroup()
end

-- lines touched by the selection (a selection ending at column 0 does not include that last line)
function Buffer:lineRange()
  local l1, _, l2, c2 = self:selection()
  if not l1 then return self.cl, self.cl end
  if c2 == 0 and l2 > l1 then l2 = l2 - 1 end
  return l1, l2
end

-- shift a position by per-line edits: edits[l] = { at = col, dn = +inserted | -removed }
-- `strict`: for the START of a selection, a position exactly at the insertion point stays put
-- (so indenting a selection that begins at column 0 still selects the whole indented line).
local function adjustPos(l, c, edits, strict)
  local e = edits[l]
  if not e then return l, c end
  if e.dn > 0 then
    if c > e.at or (c == e.at and not strict) then c = c + e.dn end
  else
    local n = -e.dn
    if c >= e.at + n then c = c - n elseif c > e.at then c = e.at end
  end
  return l, c
end

function Buffer:_applyLineEdits(l1, l2, build)
  -- build(l) -> at, text_to_insert | at, nil, removeCount   ; returns edits table
  local sel = self:selection()
  local al, ac, cl, cc = self.al, self.ac, self.cl, self.cc
  local edits = {}
  self:beginGroup()
  for l = l1, l2 do
    local at, ins, rem = build(l)
    if at then
      if ins and ins ~= "" then
        self:_edit(l, at, l, at, ins, "indent")
        edits[l] = { at = at, dn = #ins }
      elseif rem and rem > 0 then
        self:_edit(l, at, l, at + rem, "", "indent")
        edits[l] = { at = at, dn = -rem }
      end
    end
  end
  self:endGroup()
  if sel then
    local anchorFirst = cmp(al, ac, cl, cc) <= 0
    local nal, nac = adjustPos(al, ac, edits, anchorFirst)
    local ncl, ncc = adjustPos(cl, cc, edits, not anchorFirst)
    self.al, self.ac, self.cl, self.cc, self.goal = nal, nac, ncl, ncc, ncc
  else
    local ncl, ncc = adjustPos(cl, cc, edits)
    self.cl, self.cc, self.goal = ncl, ncc, ncc
  end
  self:_setAfter()
  return edits
end

function Buffer:indent()
  if not self:selection() then
    if self.unit == "\t" then return self:insert("\t", "typing") end
    local w = #self.unit
    return self:insert(string.rep(" ", w - (self.cc % w)), "typing")
  end
  local l1, l2 = self:lineRange()
  self:_applyLineEdits(l1, l2, function(l)
    if self.lines[l] == "" then return nil end
    return 0, self.unit
  end)
end

function Buffer:outdent()
  local l1, l2 = self:lineRange()
  self:_applyLineEdits(l1, l2, function(l)
    local line = self.lines[l]
    if line:sub(1, 1) == "\t" then return 0, nil, 1 end
    local n = #line:match("^ *")
    n = min(n, #self.unit)
    if n == 0 then return nil end
    return 0, nil, n
  end)
end

function Buffer:toggleComment()
  local l1, l2 = self:lineRange()
  local allCommented, minIndent, any = true, math.huge, false
  for l = l1, l2 do
    local line = self.lines[l]
    if line:match("%S") then
      any = true
      minIndent = min(minIndent, #line:match("^%s*"))
      if not line:match("^%s*%-%-") then allCommented = false end
    end
  end
  if not any then return end
  self:_applyLineEdits(l1, l2, function(l)
    local line = self.lines[l]
    if not line:match("%S") then return nil end
    if allCommented then
      local ws = #line:match("^%s*")
      local dashes = line:sub(ws + 1, ws + 3) == "-- " and 3 or 2
      return ws, nil, dashes
    end
    return minIndent, "-- "
  end)
end

function Buffer:duplicateLine()
  local l1, c1, l2, c2 = self:selection()
  if l1 then
    local text = self:rangeText(l1, c1, l2, c2)
    local cl, cc = self.cl, self.cc
    self:_edit(l2, c2, l2, c2, text, "paste")
    -- select the copy
    local el, ec = self.cl, self.cc
    self.al, self.ac = l2, c2
    self.cl, self.cc = el, ec
    self:_setAfter()
    return
  end
  local line = self.lines[self.cl]
  local cc = self.cc
  self:_edit(self.cl, #line, self.cl, #line, "\n" .. line, "paste")
  self:_setCursorRaw(self.cl, cc)
  self:_setAfter()
end

function Buffer:moveLines(dir)
  local l1, l2 = self:lineRange()
  local n = #self.lines
  if (dir < 0 and l1 == 1) or (dir > 0 and l2 == n) then return end
  local al, ac, cl, cc = self.al, self.ac, self.cl, self.cc
  local from, to = (dir < 0) and (l1 - 1) or l1, (dir < 0) and l2 or (l2 + 1)
  local block = {}
  if dir < 0 then
    for l = l1, l2 do block[#block + 1] = self.lines[l] end
    block[#block + 1] = self.lines[l1 - 1]
  else
    block[1] = self.lines[l2 + 1]
    for l = l1, l2 do block[#block + 1] = self.lines[l] end
  end
  self:_edit(from, 0, to, #self.lines[to], table.concat(block, "\n"), "move")
  self.al, self.ac = al and (al + dir) or nil, ac
  self.cl, self.cc, self.goal = cl + dir, cc, cc
  self:_setAfter()
end

----------------------------------------------------------------- search --

local function matchesIn(line, needle, matchCase, plainInit)
  local out = {}
  local hay, nd = line, needle
  if not matchCase then hay, nd = line:lower(), needle:lower() end
  local init = 1
  while true do
    local s, e = hay:find(nd, init, true)
    if not s then break end
    out[#out + 1] = { s - 1, e }
    init = s + max(#nd, 1)
  end
  return out
end

-- opts: backwards, matchCase, noWrap. Searches from the selection end (or start, backwards).
-- Returns l, c1, c2 (c2 exclusive) or nil.
function Buffer:find(needle, opts)
  opts = opts or {}
  if not needle or needle == "" then return nil end
  local n = #self.lines
  local sl, sc, el, ec = self:selection()
  local startL, startC
  if opts.backwards then startL, startC = sl or self.cl, sc or self.cc
  else startL, startC = el or self.cl, ec or self.cc end
  local passes = opts.noWrap and 0 or 1
  for step = 0, n + passes - 1 do
    local l
    if opts.backwards then l = startL - step else l = startL + step end
    local wrapped = false
    if l < 1 or l > n then
      if opts.noWrap then return nil end
      l = ((l - 1) % n) + 1
      wrapped = true
    end
    local ms = matchesIn(self.lines[l], needle, opts.matchCase)
    if opts.backwards then
      for i = #ms, 1, -1 do
        local m = ms[i]
        if step == 0 and not wrapped then
          if m[1] < startC then return l, m[1], m[2] end
        else
          return l, m[1], m[2]
        end
      end
    else
      for _, m in ipairs(ms) do
        if step == 0 and not wrapped then
          if m[1] >= startC then return l, m[1], m[2] end
        else
          return l, m[1], m[2]
        end
      end
    end
  end
  return nil
end

function Buffer:findAll(needle, opts)
  local out = {}
  if not needle or needle == "" then return out end
  for l = 1, #self.lines do
    for _, m in ipairs(matchesIn(self.lines[l], needle, opts and opts.matchCase)) do
      out[#out + 1] = { l = l, c1 = m[1], c2 = m[2] }
    end
  end
  return out
end

function Buffer:selectMatch(l, c1, c2)
  self.al, self.ac = l, c1
  self.cl, self.cc, self.goal = l, c2, c2
  self.noMerge = true
end

function Buffer:replaceAll(needle, repl, opts)
  local all = self:findAll(needle, opts)
  if #all == 0 then return 0 end
  self:beginGroup()
  for i = #all, 1, -1 do
    local m = all[i]
    self:_edit(m.l, m.c1, m.l, m.c2, repl, "replace")
  end
  self:endGroup()
  return #all
end

Buffer.helpers = { prevChar = prevChar, nextChar = nextChar, charClass = charClass,
  opensBlock = opensBlock, startsWithCloser = startsWithCloser, advance = advance }

return Buffer
