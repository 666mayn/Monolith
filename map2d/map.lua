-- Map data model + (de)serialisation. Works without LÖVE (for tools/tests);
-- uses love.filesystem automatically when it is present.
--
-- World is a sparse voxel grid, Z up, one unit per block. Block id 0 is air,
-- ids >= 1 index into map.palette. Blocks live in 16^3 chunks.
local floor = math.floor
local BASE = ((...) or ""):match("^(.*%.)[^.]+$") or "" -- "mapedit." when required as mapedit.map

local Map = {}
Map.__index = Map

local CS = 16
local CS2, CS3 = CS * CS, CS * CS * CS
local FORMAT, VERSION = "g3d-mapedit", 1
local LIMIT = 8000 -- |x|,|y|,|z| must stay below this

Map.CHUNK = CS
Map.LIMIT = LIMIT

local function ckey(cx, cy, cz)
  return (cx + 512) + (cy + 512) * 1024 + (cz + 512) * 1048576
end
Map.chunkKey = ckey

-- A new map has ONE tile type: a plain grey "Default". Everything else is made in the editor.
function Map.defaultPalette()
  return { { name = "Default", color = { 0.55, 0.55, 0.58 }, solid = true } }
end

function Map.new(opts)
  opts = opts or {}
  return setmetatable({
    name = opts.name or "untitled",
    palette = opts.palette or Map.defaultPalette(),
    sky = opts.sky or { 0.45, 0.62, 0.85 },
    chunks = {},   -- ckey -> {cx,cy,cz,data={[idx]=id},n=count}
    count = 0,     -- total non-air blocks
    dirty = {},    -- ckey -> {cx,cy,cz}  (consumed by the mesher)
    entities = {},
    entityTypes = {},   -- entity types made in the editor: { {name=, color={r,g,b}}, ... } (saved in the file)
    nextId = 1,
  }, Map)
end

------------------------------------------------------------------ blocks --

function Map:get(x, y, z)
  local cx, cy, cz = floor(x / CS), floor(y / CS), floor(z / CS)
  local c = self.chunks[ckey(cx, cy, cz)]
  if not c then return 0 end
  return c.data[(x - cx * CS) + (y - cy * CS) * CS + (z - cz * CS) * CS2] or 0
end

function Map:isSolid(x, y, z)
  local id = self:get(x, y, z)
  if id == 0 then return false end
  local def = self.palette[id]
  return not def or def.solid ~= false
end

function Map:markDirty(cx, cy, cz, lx, ly, lz)
  -- also dirty neighbours when the block touches a chunk border (faces + AO)
  local xs = { 0 }
  if lx == 0 then xs[#xs + 1] = -1 elseif lx == CS - 1 then xs[#xs + 1] = 1 end
  local ys = { 0 }
  if ly == 0 then ys[#ys + 1] = -1 elseif ly == CS - 1 then ys[#ys + 1] = 1 end
  local zs = { 0 }
  if lz == 0 then zs[#zs + 1] = -1 elseif lz == CS - 1 then zs[#zs + 1] = 1 end
  for _, ox in ipairs(xs) do
    for _, oy in ipairs(ys) do
      for _, oz in ipairs(zs) do
        local ax, ay, az = cx + ox, cy + oy, cz + oz
        self.dirty[ckey(ax, ay, az)] = { ax, ay, az }
      end
    end
  end
end

-- Returns true if something changed.
function Map:set(x, y, z, id)
  id = id or 0
  if x <= -LIMIT or x >= LIMIT or y <= -LIMIT or y >= LIMIT or z <= -LIMIT or z >= LIMIT then
    return false
  end
  local cx, cy, cz = floor(x / CS), floor(y / CS), floor(z / CS)
  local k = ckey(cx, cy, cz)
  local c = self.chunks[k]
  local lx, ly, lz = x - cx * CS, y - cy * CS, z - cz * CS
  local idx = lx + ly * CS + lz * CS2
  local old = c and c.data[idx] or 0
  if old == id then return false end

  if id ~= 0 then
    if not c then
      c = { cx = cx, cy = cy, cz = cz, data = {}, n = 0 }
      self.chunks[k] = c
    end
    if old == 0 then c.n = c.n + 1; self.count = self.count + 1 end
    c.data[idx] = id
  else
    c.data[idx] = nil
    c.n = c.n - 1
    self.count = self.count - 1
    if c.n == 0 then self.chunks[k] = nil end
  end

  self:markDirty(cx, cy, cz, lx, ly, lz)
  local h = self._hist
  if h then h:block(x, y, z, old, id) end
  return true
end

-- Fill the inclusive box. Returns the number of cells changed.
function Map:fillBox(x1, y1, z1, x2, y2, z2, id)
  if x1 > x2 then x1, x2 = x2, x1 end
  if y1 > y2 then y1, y2 = y2, y1 end
  if z1 > z2 then z1, z2 = z2, z1 end
  local n = 0
  for z = z1, z2 do
    for y = y1, y2 do
      for x = x1, x2 do
        if self:set(x, y, z, id) then n = n + 1 end
      end
    end
  end
  return n
end

function Map:eachBlock(fn)
  for _, c in pairs(self.chunks) do
    local ox, oy, oz = c.cx * CS, c.cy * CS, c.cz * CS
    for idx, id in pairs(c.data) do
      fn(ox + idx % CS, oy + floor(idx / CS) % CS, oz + floor(idx / CS2), id)
    end
  end
end

-- minx,miny,minz,maxx,maxy,maxz (inclusive block coords) or nil when empty
function Map:bounds()
  local x1, y1, z1, x2, y2, z2
  self:eachBlock(function(x, y, z)
    if not x1 then
      x1, y1, z1, x2, y2, z2 = x, y, z, x, y, z
    else
      if x < x1 then x1 = x elseif x > x2 then x2 = x end
      if y < y1 then y1 = y elseif y > y2 then y2 = y end
      if z < z1 then z1 = z elseif z > z2 then z2 = z end
    end
  end)
  return x1, y1, z1, x2, y2, z2
end

function Map:clear()
  for _, c in pairs(self.chunks) do
    self.dirty[ckey(c.cx, c.cy, c.cz)] = { c.cx, c.cy, c.cz }
  end
  self.chunks, self.count = {}, 0
end

-- Does the axis-aligned box overlap any solid block? (handy for game code)
function Map:boxHitsSolid(x1, y1, z1, x2, y2, z2)
  for z = floor(z1), floor(z2 - 1e-6) do
    for y = floor(y1), floor(y2 - 1e-6) do
      for x = floor(x1), floor(x2 - 1e-6) do
        if self:isSolid(x, y, z) then return true end
      end
    end
  end
  return false
end

-- Ray through the solid blocks; returns hx,hy,hz,nx,ny,nz,dist or nil.
function Map:raycast(ox, oy, oz, dx, dy, dz, maxDist)
  local R = require(BASE .. "raycast")
  local len = math.sqrt(dx * dx + dy * dy + dz * dz)
  return R.voxel(ox, oy, oz, dx / len, dy / len, dz / len, maxDist or 256,
    function(x, y, z) return self:isSolid(x, y, z) end)
end

---------------------------------------------------------------- entities --
-- Entity: { id, type, name, x, y, z, yaw (degrees), props = {k=v} }
-- Every mutator records into the open history transaction (if any).

function Map:_insertEntity(e, index)
  table.insert(self.entities, index or (#self.entities + 1), e)
end

function Map:_removeEntity(e)
  for i, o in ipairs(self.entities) do
    if o == e then table.remove(self.entities, i); return i end
  end
end

function Map:addEntity(e, index)
  e.id = e.id or self.nextId
  if e.id >= self.nextId then self.nextId = e.id + 1 end
  e.props = e.props or {}
  e.yaw = e.yaw or 0
  e.name = e.name or ""
  e.x, e.y, e.z = e.x or 0, e.y or 0, e.z or 0
  index = index or (#self.entities + 1)
  self:_insertEntity(e, index)
  local h = self._hist
  if h then
    h:op(function() self:_removeEntity(e) end,
         function() self:_insertEntity(e, index) end)
  end
  return e
end

function Map:removeEntity(e)
  local index = self:_removeEntity(e)
  if not index then return false end
  local h = self._hist
  if h then
    h:op(function() self:_insertEntity(e, index) end,
         function() self:_removeEntity(e) end)
  end
  return true
end

function Map:setEntityField(e, key, value)
  if type(value) == "number" then
    -- inf / NaN cannot be saved (they come back as 0) and would poison the camera maths
    if value ~= value or value == math.huge or value == -math.huge then return end
    if key == "x" or key == "y" or key == "z" then value = math.max(-LIMIT + 1, math.min(LIMIT - 1, value)) end
  end
  local old = e[key]
  if old == value then return end
  e[key] = value
  local h = self._hist
  if h then h:op(function() e[key] = old end, function() e[key] = value end) end
end

function Map:setEntityProp(e, key, value)
  if type(value) == "number" and (value ~= value or value == math.huge or value == -math.huge) then return end
  local old = e.props[key]
  if old == value then return end
  e.props[key] = value
  local h = self._hist
  if h then
    h:op(function() e.props[key] = old end, function() e.props[key] = value end)
  end
end

function Map:findEntities(typeName)
  local out = {}
  for _, e in ipairs(self.entities) do
    if not typeName or e.type == typeName then out[#out + 1] = e end
  end
  return out
end

function Map:firstEntity(typeName)
  for _, e in ipairs(self.entities) do
    if e.type == typeName then return e end
  end
end

---------------------------------------------------------- serialisation --

local function num(v)
  if v == floor(v) and v > -1e15 and v < 1e15 then return string.format("%d", v) end
  return string.format("%.8g", v)
end

local function ser(v)
  local t = type(v)
  if t == "number" then return num(v) end
  if t == "string" then return string.format("%q", v) end
  if t == "boolean" then return tostring(v) end
  return "nil"
end

function Map:serialize()
  local out = {}
  local function add(s) out[#out + 1] = s end

  add("-- g3d-mapedit map. Edit it with the editor; load it with mapedit.Map.load().\n")
  add("return {\n")
  add(string.format("  format = %q, version = %d,\n", FORMAT, VERSION))
  add(string.format("  name = %q,\n", self.name))
  add(string.format("  sky = {%s, %s, %s},\n", num(self.sky[1]), num(self.sky[2]), num(self.sky[3])))

  add("  palette = {\n")
  for _, d in ipairs(self.palette) do
    local line = string.format("    {name = %q, color = {%s, %s, %s}, solid = %s",
      d.name, num(d.color[1]), num(d.color[2]), num(d.color[3]), tostring(d.solid ~= false))
    if d.surface then line = line .. string.format(", surface = %q", d.surface) end
    if d.alpha then line = line .. ", alpha = " .. num(d.alpha) end
    if d.uv then
      line = line .. string.format(", uv = {%s, %s, %s, %s}",
        num(d.uv[1]), num(d.uv[2]), num(d.uv[3]), num(d.uv[4]))
    end
    add(line .. "},\n")
  end
  add("  },\n")

  -- chunks: run-length encoded {count, id, count, id, ...} over idx 0..4095
  local keys = {}
  for k in pairs(self.chunks) do keys[#keys + 1] = k end
  table.sort(keys)
  add("  chunks = {\n")
  for _, k in ipairs(keys) do
    local c = self.chunks[k]
    local runs, prev, cnt = {}, nil, 0
    for i = 0, CS3 - 1 do
      local v = c.data[i] or 0
      if v == prev then
        cnt = cnt + 1
      else
        if prev then runs[#runs + 1] = cnt .. "," .. prev end
        prev, cnt = v, 1
      end
    end
    runs[#runs + 1] = cnt .. "," .. prev
    add(string.format("    {%d, %d, %d, {%s}},\n", c.cx, c.cy, c.cz, table.concat(runs, ",")))
  end
  add("  },\n")

  if #self.entityTypes > 0 then
    add("  entity_types = {\n")
    for _, t in ipairs(self.entityTypes) do
      add(string.format("    {name = %q, color = {%s, %s, %s}},\n", t.name, num(t.color[1]), num(t.color[2]), num(t.color[3])))
    end
    add("  },\n")
  end

  add("  entities = {\n")
  for _, e in ipairs(self.entities) do
    local pk = {}
    for k in pairs(e.props) do pk[#pk + 1] = k end
    table.sort(pk)
    local props = {}
    for _, k in ipairs(pk) do
      props[#props + 1] = string.format("[%q] = %s", k, ser(e.props[k]))
    end
    add(string.format("    {type = %q, name = %q, x = %s, y = %s, z = %s, yaw = %s, props = {%s}},\n",
      e.type, e.name or "", num(e.x), num(e.y), num(e.z), num(e.yaw or 0), table.concat(props, ", ")))
  end
  add("  },\n")
  add("}\n")
  return table.concat(out)
end

-- Evaluate a Lua source string with an empty environment (data only).
local function sandboxLoad(str, chunkname)
  if setfenv then -- Lua 5.1 / LuaJIT (what LÖVE ships)
    local f, err = loadstring(str, chunkname)
    if not f then return nil, err end
    setfenv(f, {})
    return f
  end
  return load(str, chunkname, "t", {})
end

local function isnum(v) return type(v) == "number" and v == v end
local function isfinite(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge end
local function isint(v) return isfinite(v) and v == math.floor(v) end
-- a finite number, or `def` (a map file can hold 1e999 = inf, which the file format cannot write back)
local function fin(v, def) v = tonumber(v); if isfinite(v) then return v end return def end
local function clampCoord(v) return math.max(-LIMIT + 1, math.min(LIMIT - 1, v)) end

Map.MAX_FILE_BYTES = 32 * 1024 * 1024   -- a map file is data; refuse anything bigger before running it
local MAX_LOAD_STEPS = 2e7              -- VM instructions a map file may run while loading

function Map.deserialize(str, name)
  if type(str) ~= "string" then return nil, "not a map file" end
  if #str > Map.MAX_FILE_BYTES then return nil, "map file is too large" end
  -- precompiled bytecode (starts with ESC) is not verified by LuaJIT: only ever load text
  if str:byte(1) == 27 then return nil, "not a " .. FORMAT .. " file (binary chunk refused)" end
  local f, err = sandboxLoad(str, "=" .. (name or "map"))
  if not f then return nil, err end
  -- a data file has no loops worth millions of steps: stop "while true do end" instead of freezing the editor
  -- LuaJIT compiles a hot loop into a trace that count hooks never see, so the JIT is off while the file runs.
  local dbg = rawget(_G, "debug")
  local jit = rawget(_G, "jit")
  local jitWasOn = jit and jit.status and jit.status() and jit.off and jit.on
  if jitWasOn then jit.off() end
  local oldHook, oldMask, oldCount
  if dbg and dbg.sethook and dbg.gethook then
    oldHook, oldMask, oldCount = dbg.gethook()
    dbg.sethook(function() error("map file took too long to load", 2) end, "", MAX_LOAD_STEPS)
  end
  local ok, t = pcall(f)
  if dbg and dbg.sethook and dbg.gethook then
    if oldHook then dbg.sethook(oldHook, oldMask or "", oldCount or 0) else dbg.sethook() end
  end
  if jitWasOn then jit.on() end
  if not ok then return nil, t end
  if type(t) ~= "table" or t.format ~= FORMAT then return nil, "not a " .. FORMAT .. " file" end
  if (t.version or 1) > VERSION then return nil, "map was saved by a newer editor version" end

  local m = Map.new({ name = tostring(t.name or name or "untitled") })
  if type(t.sky) == "table" and isnum(t.sky[1]) and isnum(t.sky[2]) and isnum(t.sky[3]) then
    m.sky = { t.sky[1], t.sky[2], t.sky[3] }
  end

  if type(t.palette) == "table" and #t.palette > 0 then
    m.palette = {}
    for i, d in ipairs(t.palette) do
      local c = type(d.color) == "table" and d.color or {}
      local def = {
        name = tostring(d.name or ("block" .. i)),
        color = { tonumber(c[1]) or 1, tonumber(c[2]) or 1, tonumber(c[3]) or 1 },
        solid = d.solid ~= false,
      }
      if type(d.surface) == "string" and d.surface ~= "" then def.surface = d.surface end
      if isnum(d.alpha) then def.alpha = d.alpha end
      if type(d.uv) == "table" and #d.uv == 4 then def.uv = { d.uv[1], d.uv[2], d.uv[3], d.uv[4] } end
      m.palette[i] = def
    end
  end

  if type(t.entity_types) == "table" then
    local seen = {}
    for _, et in ipairs(t.entity_types) do
      local c = type(et) == "table" and type(et.color) == "table" and et.color or {}
      if type(et) == "table" and type(et.name) == "string" and et.name ~= "" and not seen[et.name] then
        seen[et.name] = true
        m.entityTypes[#m.entityTypes + 1] = { name = et.name,
          color = { tonumber(c[1]) or 0.8, tonumber(c[2]) or 0.8, tonumber(c[3]) or 0.8 } }
      end
    end
  end

  for _, ch in ipairs(t.chunks or {}) do
    local cx, cy, cz, runs = ch[1], ch[2], ch[3], ch[4]
    local CL = LIMIT / CS   -- chunk coordinates the editor can produce (ckey packs 10 bits per axis)
    if type(runs) == "table" and not (isint(cx) and isint(cy) and isint(cz)
        and math.abs(cx) <= CL and math.abs(cy) <= CL and math.abs(cz) <= CL) then
      return nil, "corrupt chunk position"
    end
    if isnum(cx) and isnum(cy) and isnum(cz) and type(runs) == "table" then
      local data, n, idx = {}, 0, 0
      for i = 1, #runs, 2 do
        local cnt, id = runs[i], runs[i + 1]
        if not (isint(cnt) and cnt >= 0 and isint(id)) then return nil, "corrupt chunk data" end
        if id ~= 0 then
          for j = idx, math.min(idx + cnt, CS3) - 1 do data[j] = id; n = n + 1 end
        end
        idx = idx + cnt
      end
      if n > 0 then
        m.chunks[ckey(cx, cy, cz)] = { cx = cx, cy = cy, cz = cz, data = data, n = n }
        m.count = m.count + n
        m.dirty[ckey(cx, cy, cz)] = { cx, cy, cz }
      end
    end
  end

  for _, e in ipairs(t.entities or {}) do
    if type(e) == "table" and type(e.type) == "string" then
      local props = {}
      if type(e.props) == "table" then
        for k, v in pairs(e.props) do
          local tv = type(v)
          if type(k) == "string" and ((tv == "number" and isfinite(v)) or tv == "string" or tv == "boolean") then
            props[k] = v
          end
        end
      end
      m:addEntity({
        type = e.type, name = tostring(e.name or ""),
        x = clampCoord(fin(e.x, 0)), y = clampCoord(fin(e.y, 0)), z = clampCoord(fin(e.z, 0)),
        yaw = fin(e.yaw, 0), props = props,
      })
    end
  end
  return m
end

------------------------------------------------------------------ files --

-- Optional I/O backend. A host (the Monolith Map tool) sets Map.io = { read = fn(path) -> text | nil, err,
-- write = fn(path, text) -> true, where | false, err } so maps are read/written inside ITS project folder.
-- Left nil, the love.filesystem / io.open behaviour below is used unchanged.
Map.io = nil

function Map.readFile(path)
  if Map.io and Map.io.read then
    local s, err = Map.io.read(path)
    if s then return s end
    return nil, err or ("cannot read " .. path)
  end
  if love and love.filesystem and love.filesystem.getInfo(path) then
    return (love.filesystem.read(path))
  end
  local f = io.open(path, "rb")
  if f then
    local s = f:read("*a")
    f:close()
    return s
  end
  return nil, "cannot read " .. path
end

-- While developing (running unfused from a folder) save straight into the
-- project directory so the game picks the file up. Falls back to LÖVE's save
-- directory. Returns ok, where-it-went-or-error.
Map.writeToSource = true

-- make the folder of `full` (an absolute path) if it is missing. Plain os.execute, so no extra library is needed.
local function ensureDir(full)
  local dir = full:match("^(.*)[/\\][^/\\]*$")
  if not dir or dir == "" then return end
  local f = io.open(dir .. "/.mapdir_probe", "wb")
  if f then f:close(); os.remove(dir .. "/.mapdir_probe"); return end   -- already exists
  local win = package.config:sub(1, 1) == "\\"
  pcall(os.execute, win and ('mkdir "' .. dir:gsub("/", "\\") .. '" >nul 2>nul') or ('mkdir -p "' .. dir .. '"'))
end

-- Patch-4: the plain (no Map.io) fallbacks used to open the real file with "wb", which empties it before the new text is
-- written. Same idea as the editor's atomic save: write a sibling temp file, check its size, then rename it over the target.
-- The target is left alone on any failure, and a FOLDER at the target is never moved aside.
-- Returns true | false, err, opened  (opened = the temp file could be created, i.e. the folder is writable at all).
local function plainWrite(full, str)
  local tmp = full .. ".monolith-tmp"
  local f, err = io.open(tmp, "wb")
  if not f then return false, tostring(err or "write failed"), false end
  local wok, werr = f:write(str)
  local fok = wok and f:flush()
  local cok, cerr = f:close()
  if not wok or not fok or not cok then os.remove(tmp); return false, tostring(werr or cerr or "write failed (disk full?)"), true end
  local chk = io.open(tmp, "rb")
  local size = chk and chk:seek("end")
  if chk then chk:close() end
  if size ~= #str then os.remove(tmp); return false, "write failed (disk full?)", true end
  if os.rename(tmp, full) then return true end
  -- Windows will not rename over an existing file: move the old one aside, swap, restore on failure (regular files only)
  local probe, isFile = io.open(full, "rb"), false
  if probe then local a, e = probe:read(1); isFile = not (a == nil and e ~= nil); probe:close() end
  if isFile then
    local bak = full .. ".monolith-old"
    os.remove(bak)
    if os.rename(full, bak) then
      if os.rename(tmp, full) then os.remove(bak); return true end
      os.rename(bak, full)
    end
  end
  os.remove(tmp)
  return false, "cannot replace " .. full, true
end

function Map.writeFile(path, str)
  if type(path) ~= "string" or path == "" then return false, "no path to write" end
  if type(str) ~= "string" then return false, "nothing to write" end
  if Map.io and Map.io.write then return Map.io.write(path, str) end
  -- the plain fallbacks below write to a real path: never one that climbs out of its folder
  if ("/" .. path:gsub("\\", "/") .. "/"):find("/%.%./") then return false, "that path is not allowed" end
  if love and love.filesystem then
    if Map.writeToSource and not love.filesystem.isFused() then
      local src = love.filesystem.getSource()
      if src then
        ensureDir(src .. "/" .. path)
        local full = src .. "/" .. path
        local ok, err, opened = plainWrite(full, str)
        if ok then return true, full end
        if opened then return false, err end     -- the folder is writable but the write failed: say so (as before)
        -- else the project folder cannot be written at all: fall through to LOVE's save folder (as before)
      end
    end
    local dir = path:match("^(.*)/[^/]*$")
    if dir then love.filesystem.createDirectory(dir) end
    local ok, err = love.filesystem.write(path, str)
    if ok then return true, love.filesystem.getSaveDirectory() .. "/" .. path end
    return false, err
  end
  ensureDir(path)
  local ok, err = plainWrite(path, str)
  if not ok then return false, err end
  return true, path
end

function Map.load(path)
  local s, err = Map.readFile(path)
  if not s then return nil, err end
  return Map.deserialize(s, path:match("([^/]+)%.lua$") or path)
end

function Map:save(path)
  return Map.writeFile(path, self:serialize())
end

return Map
