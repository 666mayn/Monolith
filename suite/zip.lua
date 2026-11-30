-- suite/zip.lua
-- A tiny pure-Lua ZIP writer (and a checking reader). A .love file is just a ZIP archive with main.lua at its
-- root, so this is all the "compiler" Monolith's Build tool needs.
--
--   Zip.build(entries, opts) -> bytes | nil, err
--       entries = { { name = "main.lua", data = "..." }, ... }   names use "/" and are relative (no leading "/")
--       opts.time = os.time() value stamped on every entry (default now; pass a fixed one for reproducible output)
--   Zip.read(bytes) -> { { name, size, crc, method }, ... } | nil, err
--       Reads the central directory of a ZIP and CHECKS the CRC of every stored entry. Used to verify what was just
--       built. Entries that are not "stored" (method 0) are listed but cannot be verified here.
--   Zip.extract(bytes, name) -> data | nil, err      (stored entries only)
--   Zip.crc32(str) -> number
--
-- Entries are STORED (no compression): LÖVE reads those like any other. Pure Lua, no love.*, runs on LuaJIT and 5.3+.
-- No zip64: archives up to 65535 files and 4 GB.

local Zip = {}

-------------------------------------------------------------------- bit ops --

local bxor, band, rshift
if rawget(_G, "bit") then
  bxor, band, rshift = bit.bxor, bit.band, bit.rshift
else
  -- Lua 5.3+: the operators are syntax, so they are compiled from strings (LuaJIT would not parse them)
  bxor   = load("return function(a, b) return a ~ b end")()
  band   = load("return function(a, b) return a & b end")()
  rshift = load("return function(a, n) return a >> n end")()
end

local TABLE
local function crcTable()
  if TABLE then return TABLE end
  TABLE = {}
  for i = 0, 255 do
    local c = i
    for _ = 1, 8 do
      if band(c, 1) == 1 then c = bxor(0xEDB88320, rshift(c, 1)) else c = rshift(c, 1) end
    end
    TABLE[i] = c
  end
  return TABLE
end

function Zip.crc32(s)
  local t = crcTable()
  local crc = 0xFFFFFFFF
  local byte, unpack = string.byte, unpack or table.unpack
  local n, i = #s, 1
  while i <= n do
    local j = i + 4095
    if j > n then j = n end
    local chunk = { byte(s, i, j) }
    for k = 1, #chunk do
      crc = bxor(t[band(bxor(crc, chunk[k]), 0xFF)], rshift(crc, 8))
    end
    i = j + 1
  end
  return bxor(crc, 0xFFFFFFFF) % 4294967296
end

---------------------------------------------------------------- little-endian --

local char = string.char
local function u16(n) return char(n % 256, math.floor(n / 256) % 256) end
local function u32(n)
  return char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256)
end
local function r16(s, p) local a, b = s:byte(p, p + 1); return a + b * 256 end
local function r32(s, p) local a, b, c, d = s:byte(p, p + 3); return a + b * 256 + c * 65536 + d * 16777216 end

-- os.time() -> MS-DOS time, date words (the ZIP format's clock; 1980..2107, 2s resolution)
local function dosStamp(t)
  local d = os.date("*t", t)
  local y = d.year
  if y < 1980 then y, d.month, d.day, d.hour, d.min, d.sec = 1980, 1, 1, 0, 0, 0 end
  if y > 2107 then y = 2107 end
  return d.hour * 2048 + d.min * 32 + math.floor(d.sec / 2), (y - 1980) * 512 + d.month * 32 + d.day
end

------------------------------------------------------------------------ write --

local function validName(name)
  return type(name) == "string" and name ~= "" and #name < 65535
    and not name:find("^/") and not name:find("\\", 1, true) and not name:find("%.%./") and not name:find("^%.%.")
    and not name:find("//", 1, true) and not name:find("%z")
end

function Zip.build(entries, opts)
  opts = opts or {}
  if #entries > 65535 then return nil, "too many files for a zip (" .. #entries .. ")" end
  local tm, dt = dosStamp(opts.time or os.time())
  local parts, central, offset, seen = {}, {}, 0, {}
  for _, e in ipairs(entries) do
    local name, data = e.name, e.data
    if not validName(name) then return nil, "bad file name in archive: " .. tostring(name) end
    if seen[name] then return nil, "duplicate file in archive: " .. name end
    seen[name] = true
    if type(data) ~= "string" then return nil, "no data for " .. name end
    if #data >= 4294967295 or offset >= 4294967295 then return nil, "archive too large (no zip64)" end
    local crc = Zip.crc32(data)
    local header = "PK\3\4" .. u16(20) .. u16(0) .. u16(0) .. u16(tm) .. u16(dt)
      .. u32(crc) .. u32(#data) .. u32(#data) .. u16(#name) .. u16(0) .. name
    parts[#parts + 1] = header
    parts[#parts + 1] = data
    central[#central + 1] = "PK\1\2" .. u16(20) .. u16(20) .. u16(0) .. u16(0) .. u16(tm) .. u16(dt)
      .. u32(crc) .. u32(#data) .. u32(#data) .. u16(#name) .. u16(0) .. u16(0) .. u16(0) .. u16(0)
      .. u32(0) .. u32(offset) .. name
    offset = offset + #header + #data
  end
  local cd = table.concat(central)
  parts[#parts + 1] = cd
  parts[#parts + 1] = "PK\5\6" .. u16(0) .. u16(0) .. u16(#central) .. u16(#central) .. u32(#cd) .. u32(offset) .. u16(0)
  return table.concat(parts)
end

------------------------------------------------------------------------- read --

local function eocd(bytes)
  local from = math.max(1, #bytes - 65557)
  for p = #bytes - 21, from, -1 do
    if bytes:sub(p, p + 3) == "PK\5\6" then return p end
  end
end

-- the central directory: list of { name, size, csize, crc, method, offset }
local function directory(bytes)
  if type(bytes) ~= "string" or #bytes < 22 then return nil, "not a zip (too short)" end
  local e = eocd(bytes)
  if not e then return nil, "not a zip (no end-of-directory record)" end
  local count, cdSize, cdOff = r16(bytes, e + 10), r32(bytes, e + 12), r32(bytes, e + 16)
  if cdOff + cdSize > #bytes then return nil, "corrupt zip (directory is outside the file)" end
  local list, p = {}, cdOff + 1
  for _ = 1, count do
    if bytes:sub(p, p + 3) ~= "PK\1\2" then return nil, "corrupt zip (bad directory entry)" end
    local method, crc, csize, size = r16(bytes, p + 10), r32(bytes, p + 16), r32(bytes, p + 20), r32(bytes, p + 24)
    local nlen, elen, clen, off = r16(bytes, p + 28), r16(bytes, p + 30), r16(bytes, p + 32), r32(bytes, p + 42)
    list[#list + 1] = { name = bytes:sub(p + 46, p + 45 + nlen), size = size, csize = csize, crc = crc, method = method, offset = off }
    p = p + 46 + nlen + elen + clen
  end
  return list
end

local function dataOf(bytes, ent)
  local p = ent.offset + 1
  if bytes:sub(p, p + 3) ~= "PK\3\4" then return nil, "corrupt zip (bad local header for " .. ent.name .. ")" end
  local start = p + 30 + r16(bytes, p + 26) + r16(bytes, p + 28)
  return bytes:sub(start, start + ent.csize - 1)
end

function Zip.read(bytes)
  local list, err = directory(bytes)
  if not list then return nil, err end
  for _, ent in ipairs(list) do
    if ent.method == 0 then
      local data, derr = dataOf(bytes, ent)
      if not data then return nil, derr end
      if #data ~= ent.size then return nil, "corrupt zip (size mismatch for " .. ent.name .. ")" end
      if Zip.crc32(data) ~= ent.crc then return nil, "corrupt zip (CRC mismatch for " .. ent.name .. ")" end
    end
  end
  return list
end

function Zip.extract(bytes, name)
  local list, err = directory(bytes)
  if not list then return nil, err end
  for _, ent in ipairs(list) do
    if ent.name == name then
      if ent.method ~= 0 then return nil, name .. " is compressed (method " .. ent.method .. ")" end
      return dataOf(bytes, ent)
    end
  end
  return nil, "no " .. name .. " in the archive"
end

return Zip
