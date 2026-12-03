-- code/view.lua
-- The code editor as a widget: scrolling, hit-testing, key bindings, and drawing.
-- Still no LÖVE: everything that touches the outside world goes through two tables you pass in.
-- THIS FILE IS THE CONTRACT the real glue (and your ui.lua / F11 overlay) has to satisfy.
--
-- host  (what the view needs to know / do)
--   host.lineHeight      number   pixel height of one text line
--   host.charWidth       number   pixel width of one character (the font MUST be monospace)
--   host.clipboardGet()  -> string
--   host.clipboardSet(s)
--
-- draw  (what the view draws with; the glue maps these onto love.graphics)
--   draw.rect(x, y, w, h, color)      color = { r, g, b, a? } in 0..1
--   draw.text(str, x, y, color)       y is the TOP of the text line
--   draw.clip(x, y, w, h)             start clipping (a scissor)
--   draw.unclip()
--
-- events in (the glue forwards LÖVE callbacks; `mods` = { ctrl=, alt=, shift= }, map cmd -> ctrl on macOS)
--   view:keypressed(key, mods) -> handled      key = LÖVE KeyConstant ("left", "return", "a", ...)
--   view:textinput(text)
--   view:mousepressed(x, y, button, clicks, mods) -> handled
--   view:mousemoved(x, y)  view:mousereleased(x, y, button)  view:wheelmoved(dx, dy, mods)
--   view:update(dt)    view:draw(draw, theme?)
--
-- events out
--   view.onCommand(name)   fired for keys that are not editing: "save", "find", "findNext",
--                          "findPrev", "gotoLine", "complete" (rebind in CodeView.keymap)

local BASE = ((...) or ""):match("^(.*%.)[^.]+$") or ""
local Lexer = require(BASE .. "lexer")

local floor, min, max = math.floor, math.min, math.max

local CodeView = {}
CodeView.__index = CodeView

CodeView.theme = {
  bg = { 0.095, 0.105, 0.135, 1 },
  gutter = { 0.075, 0.083, 0.108, 1 },
  gutterText = { 0.38, 0.42, 0.52, 1 },
  gutterActive = { 0.80, 0.84, 0.92, 1 },
  currentLine = { 0.13, 0.145, 0.185, 1 },
  selection = { 0.18, 0.34, 0.62, 0.65 },
  caret = { 0.95, 0.97, 1, 1 },
  bracketMatch = { 0.35, 0.45, 0.70, 0.55 },
  error = { 0.92, 0.30, 0.30, 1 },
  text = { 0.88, 0.90, 0.95, 1 },
  name = { 0.88, 0.90, 0.95, 1 },
  keyword = { 0.78, 0.56, 0.96, 1 },
  builtin = { 0.45, 0.76, 1.00, 1 },
  number = { 0.96, 0.66, 0.40, 1 },
  string = { 0.62, 0.86, 0.52, 1 },
  comment = { 0.43, 0.49, 0.58, 1 },
  operator = { 0.74, 0.78, 0.86, 1 },
  bracket = { 0.95, 0.85, 0.50, 1 },
  -- scrollbar: optional. When a theme leaves these out they are mixed from its own bg / text
  -- (see scrollColors), so the bar picks up every theme's tint on its own.
  -- scrollTrack, scrollThumb, scrollThumbHover, scrollThumbActive
}

---------------------------------------------------------- text geometry --

-- how many columns wide the text before byte `col` is on screen (tabs expand, UTF-8 chars count once)
local function visualCol(line, col, tw)
  local v = 0
  local lim = min(col, #line)
  for i = 1, lim do
    local b = line:byte(i)
    if b == 9 then v = v + tw - (v % tw)
    elseif b < 0x80 or b >= 0xC0 then v = v + 1 end
  end
  return v
end

-- columns that bytes a..e of `line` add when the text before them already ends at visual column v
local function advanceCols(line, a, e, v, tw)
  local start = v
  for i = a, e do
    local b = line:byte(i)
    if b == 9 then v = v + tw - (v % tw)
    elseif b < 0x80 or b >= 0xC0 then v = v + 1 end
  end
  return v - start
end

-- inverse of visualCol, rounding to the nearest character boundary (for clicks)
local function byteColFromVisual(line, target, tw)
  local v, i, n = 0, 1, #line
  while i <= n do
    local b = line:byte(i)
    local w, j = 1, i + 1
    if b == 9 then w = tw - (v % tw)
    else
      while j <= n and line:byte(j) >= 0x80 and line:byte(j) < 0xC0 do j = j + 1 end
    end
    if target < v + w / 2 then return i - 1 end
    v = v + w
    i = j
  end
  return n
end
CodeView.visualCol, CodeView.byteColFromVisual = visualCol, byteColFromVisual

------------------------------------------------------------------- new --

function CodeView.new(buffer, host, opts)
  opts = opts or {}
  local self = setmetatable({
    buffer = buffer, host = host,
    x = 0, y = 0, w = 400, h = 300,
    scrollX = 0, scrollY = 0,
    tabWidth = opts.tabWidth or 4,
    pad = 6,
    cache = Lexer.newCache(),
    markers = {},            -- { { line = n, kind = "error", message = "..." }, ... }
    blink = 0, dragging = false,
    sbDrag = nil,            -- scrollbar drag: distance from the thumb's top to where it was grabbed
    sbHover = false,         -- mouse is over the scrollbar (thumb brightens)
    theme = opts.theme or CodeView.theme,
    onCommand = opts.onCommand,
    focused = true,
  }, CodeView)
  buffer:listen(function(l) self.cache:invalidate(l) end)
  return self
end

function CodeView:setRect(x, y, w, h) self.x, self.y, self.w, self.h = x, y, w, h end
function CodeView:setMarkers(list) self.markers = list or {} end
function CodeView:update(dt) self.blink = self.blink + dt end
function CodeView:resetBlink() self.blink = 0 end

function CodeView:gutterWidth()
  local digits = max(3, #tostring(self.buffer:lineCount()))
  return (digits + 2) * self.host.charWidth
end

function CodeView:textOrigin() return self.x + self:gutterWidth() + self.pad end

---------------------------------------------------------------- scrollbar --
-- A plain vertical bar on the far right edge of the view. The track is always reserved (the text
-- never runs underneath it); the thumb only appears when there is something to scroll.

local SB_MIN_THUMB = 24

function CodeView:scrollbarWidth() return max(8, floor(self.host.charWidth * 0.9 + 0.5)) end

-- largest legal scrollY (clampScroll uses the same number)
function CodeView:maxScrollY()
  local lh = self.host.lineHeight
  return max(0, self.buffer:lineCount() * lh - self.h + lh * 3)
end

-- the bar's geometry: track rect, and the thumb rect (nil when nothing scrolls)
function CodeView:scrollbarRects()
  local sw = self:scrollbarWidth()
  local tx = self.x + self.w - sw
  local track = { tx, self.y, sw, self.h }
  local maxS = self:maxScrollY()
  if maxS <= 0 or self.h <= 0 then return track, nil end
  local thumbH = max(SB_MIN_THUMB, min(self.h, floor(self.h * self.h / (maxS + self.h))))
  local travel = self.h - thumbH
  local ty = self.y + floor(travel * min(1, self.scrollY / maxS) + 0.5)
  return track, { tx, ty, sw, thumbH }
end

local function inBox(r, px, py) return r and px >= r[1] and px < r[1] + r[3] and py >= r[2] and py < r[2] + r[4] end

-- scroll so the thumb's top edge sits at screen y `top` (clamped)
function CodeView:scrollToThumbTop(top)
  local _, thumb = self:scrollbarRects()
  if not thumb then return end
  local travel = self.h - thumb[4]
  if travel <= 0 then return end
  self.scrollY = (top - self.y) / travel * self:maxScrollY()
  self:clampScroll()
end

local function mix(a, b, t, alpha)
  return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t, alpha or 1 }
end

-- track / thumb / hover / drag colors. Mixed from the theme's bg and text so they blend with any
-- palette (a warm theme gets a warm bar, a blue one a blue bar); a theme can still set its own.
function CodeView.scrollColors(theme)
  local bg, fg = theme.bg, theme.text or theme.gutterText
  return theme.scrollTrack       or mix(bg, fg, 0.04),
         theme.scrollThumb       or mix(bg, fg, 0.20),
         theme.scrollThumbHover  or mix(bg, fg, 0.34),
         theme.scrollThumbActive or mix(bg, fg, 0.48)
end

function CodeView:visibleLines()
  local lh = self.host.lineHeight
  local first = floor(self.scrollY / lh) + 1
  local last = min(self.buffer:lineCount(), floor((self.scrollY + self.h) / lh) + 1)
  return first, last
end

-- pixel x of byte column c on line l (before scrolling is applied to the origin)
function CodeView:xOf(l, c)
  local line = self.buffer.lines[l]
  return self:textOrigin() - self.scrollX + visualCol(line, c, self.tabWidth) * self.host.charWidth
end

function CodeView:yOf(l) return self.y + (l - 1) * self.host.lineHeight - self.scrollY end

-- screen point -> line, byte column
function CodeView:posFromPoint(px, py)
  local lh, cw = self.host.lineHeight, self.host.charWidth
  local l = floor((py - self.y + self.scrollY) / lh) + 1
  l = max(1, min(self.buffer:lineCount(), l))
  local vcol = (px - self:textOrigin() + self.scrollX) / cw
  return l, byteColFromVisual(self.buffer.lines[l], max(0, vcol), self.tabWidth)
end

function CodeView:clampScroll()
  local lh, cw = self.host.lineHeight, self.host.charWidth
  self.scrollY = max(0, min(self.scrollY, self:maxScrollY()))
  local widest = 0
  for l = 1, self.buffer:lineCount() do
    local w = visualCol(self.buffer.lines[l], #self.buffer.lines[l], self.tabWidth)
    if w > widest then widest = w end
  end
  local viewW = self.w - self:gutterWidth() - self.pad * 2 - self:scrollbarWidth()
  self.scrollX = max(0, min(self.scrollX, max(0, widest * cw - viewW + cw * 4)))
end

function CodeView:ensureCursorVisible()
  local b, lh, cw = self.buffer, self.host.lineHeight, self.host.charWidth
  local top = (b.cl - 1) * lh
  if top < self.scrollY then self.scrollY = top
  elseif top + lh > self.scrollY + self.h then self.scrollY = top + lh - self.h end
  local cx = visualCol(b.lines[b.cl], b.cc, self.tabWidth) * cw
  local viewW = self.w - self:gutterWidth() - self.pad * 2 - self:scrollbarWidth()
  if cx < self.scrollX then self.scrollX = max(0, cx - cw * 2)
  elseif cx > self.scrollX + viewW - cw then self.scrollX = cx - viewW + cw * 3 end
  self:clampScroll()
end

function CodeView:gotoLine(n, col)
  local b = self.buffer
  n = tonumber(n)
  if not n or n ~= n then n = 1 end                 -- nil / NaN from a malformed error line: go to the top, never throw
  col = tonumber(col)
  if not col or col ~= col or col < 0 then col = 0 end
  b:setCursor(max(1, min(math.floor(n), b:lineCount())), col)
  local lh = self.host.lineHeight
  self.scrollY = max(0, (b.cl - 1) * lh - self.h / 2)   -- centre it
  self:clampScroll()
  self:ensureCursorVisible()
  self:resetBlink()
end

-------------------------------------------------------- bracket matching --

local PAIRS = { ["("] = ")", ["{"] = "}", ["["] = "]" }
local REVERSE = { [")"] = "(", ["}"] = "{", ["]"] = "[" }

-- Returns l1, c1, l2, c2 (0-based byte columns of both brackets) or nil.
-- Uses the lexer, so brackets inside strings and comments are ignored.
function CodeView:matchBracket()
  local b = self.buffer
  local function bracketAt(l, col)
    if col < 0 then return nil end
    for _, t in ipairs(self.cache:get(b.lines, l)) do
      if t[3] == "bracket" and t[1] == col + 1 then return b.lines[l]:sub(col + 1, col + 1) end
    end
  end
  local l, c = b.cl, b.cc
  local ch = bracketAt(l, c)
  if not ch then c = c - 1; ch = bracketAt(l, c) end
  if not ch then return nil end
  local open, close, dir
  if PAIRS[ch] then open, close, dir = ch, PAIRS[ch], 1 else open, close, dir = REVERSE[ch], ch, -1 end
  local depth = 0
  local limit = 3000
  local ln = l
  while ln >= 1 and ln <= b:lineCount() and limit > 0 do
    local toks = self.cache:get(b.lines, ln)
    local from, to, step = 1, #toks, 1
    if dir < 0 then from, to, step = #toks, 1, -1 end
    for i = from, to, step do
      local t = toks[i]
      if t[3] == "bracket" then
        local startCol = t[1] - 1
        local skip = (ln == l and ((dir > 0 and startCol < c) or (dir < 0 and startCol > c)))
        if not skip then
          local tc = b.lines[ln]:sub(t[1], t[1])
          if tc == open then depth = depth + dir
          elseif tc == close then depth = depth - dir end
          if depth == 0 then return l, c, ln, startCol end
        end
      end
    end
    ln = ln + dir
    limit = limit - 1
  end
  return nil
end

----------------------------------------------------------------- actions --

local function readClipboard(v) return (v.host.clipboardGet() or ""):gsub("\r\n", "\n") end

local ACTIONS = {
  left = function(v) v.buffer:moveLeft(false) end,
  left_x = function(v) v.buffer:moveLeft(true) end,
  right = function(v) v.buffer:moveRight(false) end,
  right_x = function(v) v.buffer:moveRight(true) end,
  up = function(v) v.buffer:moveUp(false) end,
  up_x = function(v) v.buffer:moveUp(true) end,
  down = function(v) v.buffer:moveDown(false) end,
  down_x = function(v) v.buffer:moveDown(true) end,
  home = function(v) v.buffer:home(false) end,
  home_x = function(v) v.buffer:home(true) end,
  end_ = function(v) v.buffer:endKey(false) end,
  end_x = function(v) v.buffer:endKey(true) end,
  pageup = function(v) v.buffer:moveUp(false, v:pageLines()) end,
  pageup_x = function(v) v.buffer:moveUp(true, v:pageLines()) end,
  pagedown = function(v) v.buffer:moveDown(false, v:pageLines()) end,
  pagedown_x = function(v) v.buffer:moveDown(true, v:pageLines()) end,
  wordleft = function(v) v.buffer:wordLeft(false) end,
  wordleft_x = function(v) v.buffer:wordLeft(true) end,
  wordright = function(v) v.buffer:wordRight(false) end,
  wordright_x = function(v) v.buffer:wordRight(true) end,
  docstart = function(v) v.buffer:docStart(false) end,
  docstart_x = function(v) v.buffer:docStart(true) end,
  docend = function(v) v.buffer:docEnd(false) end,
  docend_x = function(v) v.buffer:docEnd(true) end,
  backspace = function(v) v.buffer:backspace() end,
  delete = function(v) v.buffer:delete() end,
  delwordleft = function(v) v.buffer:deleteWordLeft() end,
  delwordright = function(v) v.buffer:deleteWordRight() end,
  newline = function(v) v.buffer:newline() end,
  indent = function(v) v.buffer:indent() end,
  outdent = function(v) v.buffer:outdent() end,
  selectall = function(v) v.buffer:selectAll() end,
  undo = function(v) v.buffer:undo() end,
  redo = function(v) v.buffer:redo() end,
  comment = function(v) v.buffer:toggleComment() end,
  duplicate = function(v) v.buffer:duplicateLine() end,
  deleteline = function(v) v.buffer:deleteLine() end,
  moveup = function(v) v.buffer:moveLines(-1) end,
  movedown = function(v) v.buffer:moveLines(1) end,
  reindent = function(v)
    local b = v.buffer
    local l1, l2 = b:lineRange()
    b:beginGroup()
    for l = l1, l2 do b:reindentLine(l) end
    b:endGroup()
  end,
  copy = function(v)
    local b = v.buffer
    local t = b:selectedText()
    if t == "" then t = b.lines[b.cl] .. "\n" end   -- no selection: copy the whole line
    v.host.clipboardSet(t)
  end,
  cut = function(v)
    local b = v.buffer
    if b:selection() then v.host.clipboardSet(b:selectedText()); b:deleteSelection()
    else v.host.clipboardSet(b.lines[b.cl] .. "\n"); b:deleteLine() end
  end,
  paste = function(v)
    local t = readClipboard(v)
    if t ~= "" then v.buffer:insert(t) end
  end,
}

CodeView.keymap = {
  ["left"] = "left", ["shift+left"] = "left_x", ["right"] = "right", ["shift+right"] = "right_x",
  ["up"] = "up", ["shift+up"] = "up_x", ["down"] = "down", ["shift+down"] = "down_x",
  ["home"] = "home", ["shift+home"] = "home_x", ["end"] = "end_", ["shift+end"] = "end_x",
  ["pageup"] = "pageup", ["shift+pageup"] = "pageup_x",
  ["pagedown"] = "pagedown", ["shift+pagedown"] = "pagedown_x",
  ["ctrl+left"] = "wordleft", ["ctrl+shift+left"] = "wordleft_x",
  ["ctrl+right"] = "wordright", ["ctrl+shift+right"] = "wordright_x",
  ["ctrl+home"] = "docstart", ["ctrl+shift+home"] = "docstart_x",
  ["ctrl+end"] = "docend", ["ctrl+shift+end"] = "docend_x",
  ["backspace"] = "backspace", ["delete"] = "delete",
  ["ctrl+backspace"] = "delwordleft", ["ctrl+delete"] = "delwordright",
  ["return"] = "newline", ["kpenter"] = "newline",
  ["tab"] = "indent", ["shift+tab"] = "outdent",
  ["ctrl+]"] = "indent", ["ctrl+["] = "outdent",
  ["ctrl+a"] = "selectall", ["ctrl+z"] = "undo", ["ctrl+y"] = "redo", ["ctrl+shift+z"] = "redo",
  ["ctrl+c"] = "copy", ["ctrl+x"] = "cut", ["ctrl+v"] = "paste",
  ["ctrl+/"] = "comment", ["ctrl+d"] = "duplicate", ["ctrl+shift+k"] = "deleteline",
  ["alt+up"] = "moveup", ["alt+down"] = "movedown", ["ctrl+shift+i"] = "reindent",
  -- not editing: forwarded to view.onCommand
  ["ctrl+s"] = "cmd:save", ["ctrl+f"] = "cmd:find", ["f3"] = "cmd:findNext",
  ["shift+f3"] = "cmd:findPrev", ["ctrl+g"] = "cmd:gotoLine", ["ctrl+space"] = "cmd:complete",
}

function CodeView:pageLines() return max(1, floor(self.h / self.host.lineHeight) - 1) end

local function combo(key, mods)
  mods = mods or {}
  return (mods.ctrl and "ctrl+" or "") .. (mods.alt and "alt+" or "") .. (mods.shift and "shift+" or "") .. key
end

function CodeView:keypressed(key, mods)
  local action = CodeView.keymap[combo(key, mods)]
  if not action then return false end
  local cmd = action:match("^cmd:(.+)$")
  if cmd then
    if self.onCommand then self.onCommand(cmd) end
    return true
  end
  ACTIONS[action](self)
  self:resetBlink()
  self:ensureCursorVisible()
  return true
end

function CodeView:textinput(t)
  if not t or t == "" or t:find("%c") then return false end   -- Tab/Enter arrive as keypressed
  self.buffer:typeChar(t)
  self:resetBlink()
  self:ensureCursorVisible()
  return true
end

------------------------------------------------------------------ mouse --

function CodeView:contains(px, py)
  return px >= self.x and px < self.x + self.w and py >= self.y and py < self.y + self.h
end

function CodeView:mousepressed(px, py, button, clicks, mods)
  if button ~= 1 or not self:contains(px, py) then return false end
  local l, c = self:posFromPoint(px, py)
  local b = self.buffer
  clicks = clicks or 1
  local track, thumb = self:scrollbarRects()
  if inBox(track, px, py) then                       -- the scrollbar: grab the thumb, or jump the thumb to the click
    if thumb then
      if not inBox(thumb, px, py) then self:scrollToThumbTop(py - thumb[4] / 2) end
      local _, t2 = self:scrollbarRects()
      self.sbDrag = py - t2[2]
    end
    return true
  end
  if px < self.x + self:gutterWidth() then
    b:selectLine(l)                                  -- click the gutter: select the line
  elseif clicks >= 3 then
    b:setCursor(l, c); b:selectLine(l)
  elseif clicks == 2 then
    b:setCursor(l, c); b:selectWord()
  else
    b:setCursor(l, c, mods and mods.shift)
    self.dragging = true
  end
  self:resetBlink()
  return true
end

function CodeView:mousemoved(px, py)
  if self.sbDrag then self:scrollToThumbTop(py - self.sbDrag); return end
  self.sbHover = inBox((self:scrollbarRects()), px, py)
  if not self.dragging then return end
  local l, c = self:posFromPoint(px, py)
  self.buffer:setCursor(l, c, true)
  self:ensureCursorVisible()
end

function CodeView:mousereleased() self.dragging = false; self.sbDrag = nil end

function CodeView:wheelmoved(dx, dy, mods)
  local lh = self.host.lineHeight
  if mods and mods.shift then self.scrollX = self.scrollX - dy * lh * 3
  else
    self.scrollY = self.scrollY - dy * lh * 3
    self.scrollX = self.scrollX - dx * lh * 3
  end
  self:clampScroll()
end

----------------------------------------------------------------- drawing --

function CodeView:draw(d, theme)
  theme = theme or self.theme
  local b = self.buffer
  local lh, cw = self.host.lineHeight, self.host.charWidth
  local gw = self:gutterWidth()
  local sbw = self:scrollbarWidth()
  local first, last = self:visibleLines()
  local sl, sc, el, ec = b:selection()

  d.rect(self.x, self.y, self.w, self.h, theme.bg)
  -- optional decoration between the background and the text (the host sets CodeView.underlay; nil = nothing)
  local underlay = self.underlay or CodeView.underlay
  if underlay then underlay(self.x + gw, self.y, self.w - gw - sbw, self.h) end
  d.clip(self.x + gw, self.y, self.w - gw - sbw, self.h)

  local m1l, m1c, m2l, m2c = self:matchBracket()

  for l = first, last do
    local line = b.lines[l]
    local y = self:yOf(l)
    if l == b.cl and not sl then d.rect(self.x + gw, y, self.w - gw - sbw, lh, theme.currentLine) end
    if sl and l >= sl and l <= el then
      local from = (l == sl) and sc or 0
      local to = (l == el) and ec or #line
      local x1, x2 = self:xOf(l, from), self:xOf(l, to) + ((l < el) and cw or 0)
      if x2 > x1 then d.rect(x1, y, x2 - x1, lh, theme.selection) end
    end
    if m1l then
      if l == m1l then d.rect(self:xOf(l, m1c), y, cw, lh, theme.bracketMatch) end
      if l == m2l then d.rect(self:xOf(l, m2c), y, cw, lh, theme.bracketMatch) end
    end
    -- Tokens are walked left to right with the visual column carried along, so a line costs one pass
    -- (xOf per token restarted from the line start: quadratic on a minified / single-line file).
    -- Tokens left of the view are skipped without building their string; drawing stops at the right edge.
    do
      local tw = self.tabWidth
      local x0 = self:textOrigin() - self.scrollX
      local left, right = self.x + gw, self.x + self.w - sbw
      local v, pos = 0, 1
      for _, t in ipairs(self.cache:get(b.lines, l)) do
        if t[1] > pos then v = v + advanceCols(line, pos, t[1] - 1, v, tw); pos = t[1] end
        local x = x0 + v * cw
        if x > right then break end
        local w = advanceCols(line, t[1], t[2], v, tw)
        pos = t[2] + 1
        if t[3] ~= "space" and x + w * cw >= left then
          local s = line:sub(t[1], t[2])
          if s:find("\t", 1, true) then s = s:gsub("\t", string.rep(" ", tw)) end
          d.text(s, x, y, theme[t[3]] or theme.text)
        end
        v = v + w
      end
    end
    for _, mk in ipairs(self.markers) do
      if mk.line == l then
        local x1 = self:xOf(l, #line:match("^%s*"))
        local x2 = max(self:xOf(l, #line), x1 + cw)
        d.rect(x1, y + lh - 2, x2 - x1, 2, theme.error)
      end
    end
  end

  if self.focused and (self.blink % 1.0) < 0.5 and b.cl >= first and b.cl <= last then
    d.rect(self:xOf(b.cl, b.cc), self:yOf(b.cl), 2, lh, theme.caret)
  end
  d.unclip()

  -- gutter, drawn last so scrolled text never shows through it
  d.rect(self.x, self.y, gw, self.h, theme.gutter)
  d.clip(self.x, self.y, gw, self.h)
  for l = first, last do
    local num = tostring(l)
    local active = (l == b.cl)
    d.text(num, self.x + gw - cw * 1 - #num * cw, self:yOf(l), active and theme.gutterActive or theme.gutterText)
    for _, mk in ipairs(self.markers) do
      if mk.line == l then d.rect(self.x + 3, self:yOf(l) + lh / 2 - 3, 6, 6, theme.error) end
    end
  end
  d.unclip()

  -- scrollbar, last: track always, thumb only when there is something to scroll
  local cTrack, cThumb, cHover, cActive = CodeView.scrollColors(theme)
  local track, thumb = self:scrollbarRects()
  d.rect(track[1], track[2], track[3], track[4], cTrack)
  if thumb then
    local c = self.sbDrag and cActive or (self.sbHover and cHover or cThumb)
    d.rect(thumb[1] + 1, thumb[2] + 1, thumb[3] - 2, thumb[4] - 2, c)
  end
end

-- a draw table that records calls instead of drawing: for tests and for debugging layout
function CodeView.recorder()
  local calls = {}
  local function rec(name) return function(...) calls[#calls + 1] = { name, ... } end end
  return { rect = rec("rect"), text = rec("text"), clip = rec("clip"), unclip = rec("unclip") }, calls
end

return CodeView
