-- tests/utf8_shim.lua : a pure-Lua stand-in for LOVE's built-in `utf8` module, so the suite runs under plain `luajit`
-- (stock LuaJIT is Lua 5.1 and has no utf8 library; LOVE injects one at runtime). Real utf8 (Lua 5.3+/texlua/LOVE) wins when present.
-- Use:  utf8 = utf8 or require("tests.utf8_shim")
local M = {}
M.charpattern = "[\0-\x7F\xC2-\xFD][\x80-\xBF]*"

function M.char(...)
  local out = {}
  for i = 1, select("#", ...) do
    local c = select(i, ...)
    if c < 0x80 then out[i] = string.char(c)
    elseif c < 0x800 then out[i] = string.char(0xC0 + math.floor(c / 0x40), 0x80 + c % 0x40)
    elseif c < 0x10000 then out[i] = string.char(0xE0 + math.floor(c / 0x1000), 0x80 + math.floor(c / 0x40) % 0x40, 0x80 + c % 0x40)
    else out[i] = string.char(0xF0 + math.floor(c / 0x40000), 0x80 + math.floor(c / 0x1000) % 0x40, 0x80 + math.floor(c / 0x40) % 0x40, 0x80 + c % 0x40) end
  end
  return table.concat(out)
end

-- decode the character starting at byte i -> codepoint, next byte index  (nil when i is not a valid start)
local function decode(s, i)
  local c = s:byte(i)
  if not c then return nil end
  if c < 0x80 then return c, i + 1 end
  local n = c >= 0xF0 and 3 or c >= 0xE0 and 2 or c >= 0xC0 and 1 or nil
  if not n or c > 0xF4 then return nil end
  local cp = c % (n == 3 and 8 or n == 2 and 16 or 32)
  for k = 1, n do
    local b = s:byte(i + k)
    if not b or b < 0x80 or b > 0xBF then return nil end
    cp = cp * 64 + (b - 0x80)
  end
  return cp, i + n + 1
end

local function posrel(pos, len) if pos >= 0 then return pos elseif -pos > len then return 0 else return len + pos + 1 end end

function M.len(s, i, j)
  i = posrel(i or 1, #s); j = posrel(j or -1, #s)
  local n = 0
  while i <= j do
    local _, nxt = decode(s, i)
    if not nxt then return nil, i end
    i = nxt; n = n + 1
  end
  return n
end

function M.codepoint(s, i, j)
  i = posrel(i or 1, #s); j = posrel(j or i, #s)
  local out = {}
  while i <= j do
    local cp, nxt = decode(s, i)
    if not cp then error("invalid UTF-8 code", 2) end
    out[#out + 1] = cp; i = nxt
  end
  return (unpack or table.unpack)(out)
end

local function iscont(s, i) local b = s:byte(i); return b and b >= 0x80 and b < 0xC0 end

function M.offset(s, n, i)
  local len = #s
  i = posrel(i or (n > 0 and 1 or len + 1), len)
  if n == 0 then while i > 1 and iscont(s, i) do i = i - 1 end return i end
  if iscont(s, i) then error("initial position is a continuation byte", 2) end
  if n < 0 then
    while n < 0 and i > 1 do
      repeat i = i - 1 until i <= 1 or not iscont(s, i)
      n = n + 1
    end
  else
    n = n - 1
    while n > 0 and i <= len do
      repeat i = i + 1 until not iscont(s, i)
      n = n - 1
    end
  end
  if n == 0 then return i end
  return nil
end

function M.codes(s)
  return function(_, i)
    i = i == 0 and 1 or select(2, decode(s, i))
    if not i or i > #s then return nil end
    local cp = decode(s, i)
    if not cp then error("invalid UTF-8 code", 2) end
    return i, cp
  end, s, 0
end

return M
