-- suite/prompt.lua
-- A one-line modal input with an optional filtered list. Pure Lua (no love.*): the shell feeds it
-- keys and gives it a `draw` table + `host` like the code editor's. Used for Ctrl+P (open file),
-- find, go to line, save as.
--
--   local p = Prompt.new{
--     label = "Open file", text = "",
--     items = { "main.lua", ... },          -- optional: shows a fuzzy-filtered list
--     keepOpen = false,                      -- true: Enter does not close it (find-next)
--     onChange = function(text) end,
--     onSubmit = function(text, item, mods) end,   -- item = highlighted list entry (or nil)
--     onCancel = function() end,
--     clipboardGet = function() return "" end,
--   }
--   p:keypressed(key, mods)  p:textinput(t)  p:draw(d, host, x, y, w, theme)
--   p.closed becomes true when it is finished; the shell then drops it.

local Prompt = {}
Prompt.__index = Prompt

local MAX_ROWS = 10

-- fuzzy subsequence score, higher is better, nil = no match
local function score(s, q)
  if q == "" then return 0 end
  local pos, sc, last = 1, 0, 0
  for i = 1, #q do
    local at = s:find(q:sub(i, i), pos, true)
    if not at then return nil end
    sc = sc + 1
    if at == last + 1 then sc = sc + 3 end
    local prev = at > 1 and s:sub(at - 1, at - 1) or "/"
    if prev == "/" or prev == "_" or prev == "." or prev == "-" then sc = sc + 2 end
    last, pos = at, at + 1
  end
  return sc * 10 - #s
end
Prompt.score = score

function Prompt.new(opts)
  local p = setmetatable({
    label = opts.label or "", text = opts.text or "", items = opts.items,
    keepOpen = opts.keepOpen, onChange = opts.onChange, onSubmit = opts.onSubmit,
    onCancel = opts.onCancel, clipboardGet = opts.clipboardGet,
    shown = {}, sel = 1, closed = false,
  }, Prompt)
  p:refilter()
  return p
end

function Prompt:refilter()
  if not self.items then return end
  local q, out = self.text:lower(), {}
  for _, item in ipairs(self.items) do
    local sc = score(item:lower(), q)
    if sc then out[#out + 1] = { item = item, score = sc } end
  end
  table.sort(out, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.item < b.item
  end)
  self.shown, self.sel = out, 1
end

function Prompt:selected() local e = self.shown[self.sel]; return e and e.item end

function Prompt:close() self.closed = true end

local function changed(self)
  self:refilter()
  if self.onChange then self.onChange(self.text) end
end

-- drop the last UTF-8 character
local function popChar(s)
  local i = #s
  while i > 1 and s:byte(i) >= 0x80 and s:byte(i) < 0xC0 do i = i - 1 end
  return s:sub(1, i - 1)
end

function Prompt:keypressed(key, mods)
  mods = mods or {}
  if key == "escape" then
    self:close()
    if self.onCancel then self.onCancel() end
  elseif key == "return" or key == "kpenter" then
    local item = self:selected()
    if self.items and not item and self.text == "" then return true end
    if not self.keepOpen then self:close() end
    if self.onSubmit then self.onSubmit(self.text, item, mods) end
  elseif key == "backspace" then
    if mods.ctrl then self.text = "" else self.text = popChar(self.text) end
    changed(self)
  elseif key == "up" then
    if #self.shown > 0 then self.sel = (self.sel - 2) % #self.shown + 1 end
  elseif key == "down" then
    if #self.shown > 0 then self.sel = self.sel % #self.shown + 1 end
  elseif key == "v" and mods.ctrl and self.clipboardGet then
    local clip = (self.clipboardGet() or ""):match("^[^\r\n]*")
    if clip ~= "" then self.text = self.text .. clip; changed(self) end
  end
  return true   -- modal: nothing leaks through to the tool underneath
end

function Prompt:textinput(t)
  if not t or t == "" or t:find("%c") then return true end
  self.text = self.text .. t
  changed(self)
  return true
end

local function utf8len(s)
  local n = 0
  for _ in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + 1 end
  return n
end

-- theme: { panel, panelText, dim, accent, selected, caret }
function Prompt:draw(d, host, x, y, w, theme)
  local lh, cw = host.lineHeight, host.charWidth
  local bw = math.min(w - 40, 40 * cw + 80)
  local bx = x + (w - bw) / 2
  local rowH = lh + 4
  local rows = math.min(#self.shown, MAX_ROWS)
  local bh = rowH + 6 + rows * rowH

  d.rect(bx - 1, y - 1, bw + 2, bh + 2, theme.accent)
  d.rect(bx, y, bw, bh, theme.panel)
  d.clip(bx, y, bw, bh)
  local label = self.label .. ": "
  d.text(label, bx + 8, y + 5, theme.dim)
  local tx = bx + 8 + utf8len(label) * cw
  d.text(self.text, tx, y + 5, theme.panelText)
  d.rect(tx + utf8len(self.text) * cw, y + 5, 2, lh, theme.caret)

  -- keep the highlighted row on screen: window the list around it
  local first = math.max(1, math.min(self.sel - MAX_ROWS + 1, #self.shown - MAX_ROWS + 1))
  for r = 1, rows do
    local i = first + r - 1
    local ry = y + rowH + 6 + (r - 1) * rowH
    if i == self.sel then d.rect(bx, ry, bw, rowH, theme.selected) end
    d.text(self.shown[i].item, bx + 8, ry + 2, theme.panelText)
  end
  d.unclip()
end

return Prompt
