-- ai/json.lua
-- Minimal pure-Lua JSON encoder/decoder for Ollama HTTP payloads.
-- Works on LuaJIT (5.1) and Lua 5.3+, with no external dependencies.

local Json = {}

local ESCAPE = {
  ['"']  = '\\"',
  ['\\'] = '\\\\',
  ['\b'] = '\\b',
  ['\f'] = '\\f',
  ['\n'] = '\\n',
  ['\r'] = '\\r',
  ['\t'] = '\\t',
}

local function encodeString(s)
  return '"' .. s:gsub('[%z\1-\31\\"]', function(c)
    return ESCAPE[c] or string.format("\\u%04x", c:byte())
  end) .. '"'
end

local function isArray(t)
  local max, count = 0, 0
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then return false end
    if k > max then max = k end
    count = count + 1
  end
  return count > 0 and max == count
end

local function encodeValue(v, seen)
  local tv = type(v)
  if v == nil then return "null"
  elseif tv == "boolean" then return v and "true" or "false"
  elseif tv == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "null" end
    return tostring(v)
  elseif tv == "string" then
    return encodeString(v)
  elseif tv == "table" then
    if seen[v] then error("json: circular reference") end
    seen[v] = true
    local out = {}
    if isArray(v) then
      for i = 1, #v do out[i] = encodeValue(v[i], seen) end
      seen[v] = nil
      return "[" .. table.concat(out, ",") .. "]"
    else
      local keys = {}
      for k in pairs(v) do
        if type(k) == "string" then keys[#keys + 1] = k end
      end
      table.sort(keys)
      for i = 1, #keys do
        local k = keys[i]
        out[i] = encodeString(k) .. ":" .. encodeValue(v[k], seen)
      end
      seen[v] = nil
      return "{" .. table.concat(out, ",") .. "}"
    end
  end
  error("json: unsupported type " .. tv)
end

function Json.encode(v)
  return encodeValue(v, {})
end

--------------------------------------------------------------------- decode --

local UNESCAPE = {
  ['"']  = '"',
  ['\\'] = '\\',
  ['/']  = '/',
  ['b']  = '\b',
  ['f']  = '\f',
  ['n']  = '\n',
  ['r']  = '\r',
  ['t']  = '\t',
}

local function codepointToUtf8(cp)
  if cp <= 0x7F then
    return string.char(cp)
  elseif cp <= 0x7FF then
    return string.char(0xC0 + math.floor(cp / 64), 0x80 + (cp % 64))
  elseif cp <= 0xFFFF then
    return string.char(
      0xE0 + math.floor(cp / 4096),
      0x80 + (math.floor(cp / 64) % 64),
      0x80 + (cp % 64)
    )
  else
    return string.char(
      0xF0 + math.floor(cp / 262144),
      0x80 + (math.floor(cp / 4096) % 64),
      0x80 + (math.floor(cp / 64) % 64),
      0x80 + (cp % 64)
    )
  end
end

local function skipWS(s, i)
  local _, j = s:find("^[ \t\r\n]*", i)
  return (j or (i - 1)) + 1
end

local parseValue

local function parseString(s, i)
  local out = {}
  i = i + 1 -- skip opening '"'
  local len = #s
  while i <= len do
    local c = s:sub(i, i)
    if c == '"' then
      return table.concat(out), i + 1
    elseif c == "\\" then
      local nx = s:sub(i + 1, i + 1)
      if nx == "" then return nil, "unterminated escape" end
      if UNESCAPE[nx] then
        out[#out + 1] = UNESCAPE[nx]
        i = i + 2
      elseif nx == "u" then
        local hex = s:sub(i + 2, i + 5)
        local cp = tonumber(hex, 16)
        if not cp or #hex < 4 then return nil, "invalid \\u escape" end
        i = i + 6
        if cp >= 0xD800 and cp <= 0xDBFF and s:sub(i, i + 1) == "\\u" then
          local lo = tonumber(s:sub(i + 2, i + 5), 16)
          if lo and lo >= 0xDC00 and lo <= 0xDFFF then
            cp = 0x10000 + (cp - 0xD800) * 0x400 + (lo - 0xDC00)
            i = i + 6
          end
        end
        out[#out + 1] = codepointToUtf8(cp)
      else
        return nil, "invalid escape \\" .. nx
      end
    else
      local nextSpecial = s:find('[\\"]', i)
      if not nextSpecial then return nil, "unterminated string" end
      out[#out + 1] = s:sub(i, nextSpecial - 1)
      i = nextSpecial
    end
  end
  return nil, "unterminated string"
end

local function parseNumber(s, i)
  local _, e = s:find("^%-?%d+%.?%d*[eE]?[%+%-]?%d*", i)
  if not e then return nil, "invalid number" end
  local n = tonumber(s:sub(i, e))
  if not n then return nil, "invalid number" end
  return n, e + 1
end

local function parseArray(s, i)
  local arr = {}
  i = skipWS(s, i + 1)
  if s:sub(i, i) == "]" then return arr, i + 1 end
  while true do
    local val, nx = parseValue(s, i)
    if nx == nil or type(nx) == "string" then return nil, nx or "invalid array element" end
    arr[#arr + 1] = val
    i = skipWS(s, nx)
    local c = s:sub(i, i)
    if c == "]" then return arr, i + 1 end
    if c ~= "," then return nil, "expected ',' or ']'" end
    i = skipWS(s, i + 1)
  end
end

local function parseObject(s, i)
  local obj = {}
  i = skipWS(s, i + 1)
  if s:sub(i, i) == "}" then return obj, i + 1 end
  while true do
    if s:sub(i, i) ~= '"' then return nil, "expected string key" end
    local key, nx = parseString(s, i)
    if not key then return nil, nx end
    i = skipWS(s, nx)
    if s:sub(i, i) ~= ":" then return nil, "expected ':'" end
    i = skipWS(s, i + 1)
    local val, vx = parseValue(s, i)
    if vx == nil or type(vx) == "string" then return nil, vx or "invalid object value" end
    obj[key] = val
    i = skipWS(s, vx)
    local c = s:sub(i, i)
    if c == "}" then return obj, i + 1 end
    if c ~= "," then return nil, "expected ',' or '}'" end
    i = skipWS(s, i + 1)
  end
end

parseValue = function(s, i)
  i = skipWS(s, i)
  local c = s:sub(i, i)
  if c == "" then return nil, "unexpected end of json"
  elseif c == '"' then return parseString(s, i)
  elseif c == "{" then return parseObject(s, i)
  elseif c == "[" then return parseArray(s, i)
  elseif c == "t" and s:sub(i, i + 3) == "true" then return true, i + 4
  elseif c == "f" and s:sub(i, i + 4) == "false" then return false, i + 5
  elseif c == "n" and s:sub(i, i + 3) == "null" then return nil, i + 4
  elseif c == "-" or c:match("%d") then return parseNumber(s, i)
  end
  return nil, "unexpected character '" .. c .. "'"
end

function Json.decode(s)
  if type(s) ~= "string" then return nil, "expected string" end
  local val, nx = parseValue(s, 1)
  if type(nx) == "string" then return nil, nx end
  local rest = skipWS(s, nx)
  if rest <= #s then return nil, "trailing characters" end
  return val
end

return Json
