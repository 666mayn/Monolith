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

local MAX_DEPTH = 200   -- nesting cap for both encode and decode (stops runaway recursion)

-- Length n if `t` should be written as a JSON array, else nil. Holes inside the array become null
-- (so {1, nil, 3} round-trips as [1,null,3]); a table that is too sparse to be a list, or that has
-- non-integer keys, is written as an object instead.
local function arrayLength(t)
  local max, count = 0, 0
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then return nil end
    if k > max then max = k end
    count = count + 1
  end
  if count == 0 or max > count * 2 + 16 then return nil end
  return max
end

local function encodeValue(v, seen, depth)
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
    if depth > MAX_DEPTH then error("json: nesting too deep") end
    seen[v] = true
    local out = {}
    local n = arrayLength(v)
    if n then
      for i = 1, n do out[i] = encodeValue(v[i], seen, depth + 1) end
      seen[v] = nil
      return "[" .. table.concat(out, ",") .. "]"
    else
      local keys, names = {}, {}
      for k in pairs(v) do
        local tk = type(k)
        if tk == "string" then names[k] = k
        elseif tk == "number" then names[k] = tostring(k)   -- sparse / mixed tables keep their integer keys as "3"
        else error("json: unsupported key type " .. tk) end
        keys[#keys + 1] = k
      end
      table.sort(keys, function(a, b) return names[a] < names[b] end)
      for i = 1, #keys do
        local k = keys[i]
        out[i] = encodeString(names[k]) .. ":" .. encodeValue(v[k], seen, depth + 1)
      end
      seen[v] = nil
      return "{" .. table.concat(out, ",") .. "}"
    end
  end
  error("json: unsupported type " .. tv)
end

function Json.encode(v)
  return encodeValue(v, {}, 0)
end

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
        if cp >= 0xD800 and cp <= 0xDFFF then cp = 0xFFFD end   -- unpaired surrogate: not encodable as UTF-8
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
  -- JSON grammar: -? (0 | [1-9][0-9]*) (. [0-9]+)? ([eE] [+-]? [0-9]+)?
  local _, e = s:find("^%-?%d+", i)
  if not e then return nil, "invalid number" end
  local intPart = s:sub(i, e)
  if intPart:match("^%-?0%d") then return nil, "invalid number (leading zero)" end
  local _, fe = s:find("^%.%d+", e + 1)
  if fe then e = fe elseif s:sub(e + 1, e + 1) == "." then return nil, "invalid number" end
  local _, ee = s:find("^[eE][%+%-]?%d+", e + 1)
  if ee then e = ee elseif s:find("^[eE]", e + 1) then return nil, "invalid number" end
  local n = tonumber(s:sub(i, e))
  if not n then return nil, "invalid number" end
  return n, e + 1
end

local function parseArray(s, i, depth)
  local arr, n = {}, 0
  if depth > MAX_DEPTH then return nil, "nesting too deep" end
  i = skipWS(s, i + 1)
  if s:sub(i, i) == "]" then return arr, i + 1 end
  while true do
    local val, nx = parseValue(s, i, depth + 1)
    if nx == nil or type(nx) == "string" then return nil, nx or "invalid array element" end
    n = n + 1
    arr[n] = val   -- explicit index: a JSON null leaves a hole instead of shifting later elements down
    i = skipWS(s, nx)
    local c = s:sub(i, i)
    if c == "]" then return arr, i + 1 end
    if c ~= "," then return nil, "expected ',' or ']'" end
    i = skipWS(s, i + 1)
  end
end

local function parseObject(s, i, depth)
  local obj = {}
  if depth > MAX_DEPTH then return nil, "nesting too deep" end
  i = skipWS(s, i + 1)
  if s:sub(i, i) == "}" then return obj, i + 1 end
  while true do
    if s:sub(i, i) ~= '"' then return nil, "expected string key" end
    local key, nx = parseString(s, i)
    if not key then return nil, nx end
    i = skipWS(s, nx)
    if s:sub(i, i) ~= ":" then return nil, "expected ':'" end
    i = skipWS(s, i + 1)
    local val, vx = parseValue(s, i, depth + 1)
    if vx == nil or type(vx) == "string" then return nil, vx or "invalid object value" end
    obj[key] = val
    i = skipWS(s, vx)
    local c = s:sub(i, i)
    if c == "}" then return obj, i + 1 end
    if c ~= "," then return nil, "expected ',' or '}'" end
    i = skipWS(s, i + 1)
  end
end

parseValue = function(s, i, depth)
  i = skipWS(s, i)
  local c = s:sub(i, i)
  if c == "" then return nil, "unexpected end of json"
  elseif c == '"' then return parseString(s, i)
  elseif c == "{" then return parseObject(s, i, depth)
  elseif c == "[" then return parseArray(s, i, depth)
  elseif c == "t" and s:sub(i, i + 3) == "true" then return true, i + 4
  elseif c == "f" and s:sub(i, i + 4) == "false" then return false, i + 5
  elseif c == "n" and s:sub(i, i + 3) == "null" then return nil, i + 4
  elseif c == "-" or c:match("%d") then return parseNumber(s, i)
  end
  return nil, "unexpected character '" .. c .. "'"
end

function Json.decode(s)
  if type(s) ~= "string" then return nil, "expected string" end
  local val, nx = parseValue(s, 1, 0)
  if type(nx) == "string" then return nil, nx end
  local rest = skipWS(s, nx)
  if rest <= #s then return nil, "trailing characters" end
  return val
end

return Json
