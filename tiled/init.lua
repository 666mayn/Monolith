-- tiled/init.lua
-- Native Tiled (.tmj / .json and Tiled .lua) loader + LÖVE2D orthogonal/isometric renderer.
-- Pure-Lua parsing & math (works headless in tests without `love`), with LÖVE2D drawing when
-- `love.graphics` is present.

local Json = require("ai.json")

local Tiled = {}
Tiled.__index = Tiled

local floor = math.floor

-- Tiled GID flip flags (top 3 bits of 32-bit unsigned GID)
local FLIP_H = 0x80000000
local FLIP_V = 0x40000000
local FLIP_D = 0x20000000

local function decodeGid(raw)
  if type(raw) ~= "number" or raw <= 0 then return 0, false, false, false end
  local fh = raw >= FLIP_H
  if fh then raw = raw - FLIP_H end
  local fv = raw >= FLIP_V
  if fv then raw = raw - FLIP_V end
  local fd = raw >= FLIP_D
  if fd then raw = raw - FLIP_D end
  return floor(raw), fh, fv, fd
end
Tiled.decodeGid = decodeGid

-- Compute LÖVE draw transform (r, sx, sy, ox, oy) around tile center (tw/2, th/2).
local function tileTransform(fh, fv, fd, tw, th)
  local r, sx, sy = 0, 1, 1
  if fd then
    r = math.pi / 2
    sy = -sy
    if fh then sx = -sx end
    if fv then sy = -sy end
  else
    if fh then sx = -1 end
    if fv then sy = -1 end
  end
  return r, sx, sy, tw * 0.5, th * 0.5
end

-- Normalize relative paths like "maps/../assets/tiles.png" -> "assets/tiles.png"
local function normPath(baseDir, rel)
  rel = tostring(rel or ""):gsub("\\", "/")
  if rel == "" then return "" end
  local combined = (baseDir and baseDir ~= "") and (baseDir .. "/" .. rel) or rel
  local parts = {}
  for seg in combined:gmatch("[^/]+") do
    if seg == ".." then
      if #parts > 0 and parts[#parts] ~= ".." then parts[#parts] = nil end
    elseif seg ~= "." then
      parts[#parts + 1] = seg
    end
  end
  return table.concat(parts, "/")
end
Tiled.normPath = normPath

local function dirOf(path)
  return (tostring(path or ""):gsub("\\", "/"):match("^(.*)/[^/]+$")) or ""
end

local function parseLuaTable(text, name)
  local loader = loadstring or load
  local env = {}
  local fn, err
  if setfenv then
    fn, err = loader(text, "=" .. (name or "tiled.lua"))
    if fn then setfenv(fn, env) end
  else
    fn, err = load(text, "=" .. (name or "tiled.lua"), "t", env)
  end
  if not fn then return nil, tostring(err) end
  local ok, res = pcall(fn)
  if not ok then return nil, tostring(res) end
  if type(res) ~= "table" then return nil, "Tiled Lua file did not return a table" end
  return res
end

function Tiled.isTiledTable(t)
  return type(t) == "table" and t.format ~= "g3d-mapedit"
    and type(t.layers) == "table" and type(t.tilewidth) == "number" and type(t.tileheight) == "number"
end

function Tiled.parse(text, path)
  if type(text) ~= "string" or text == "" then return nil, "empty map" end
  local ext = (tostring(path or ""):match("%.([^%.]+)$") or ""):lower()
  if ext == "lua" then
    local t, err = parseLuaTable(text, path)
    if not t then return nil, err end
    if not Tiled.isTiledTable(t) then return nil, "not a Tiled map" end
    return t
  end
  local t, err = Json.decode(text)
  if not t then return nil, "invalid JSON: " .. tostring(err) end
  if not Tiled.isTiledTable(t) then return nil, "not a Tiled map" end
  return t
end

-- Load a Tiled map from `path` using `readFn(relPath) -> bytes`.
function Tiled.load(path, opts)
  opts = opts or {}
  local readFn = opts.read or function(p)
    if love and love.filesystem and love.filesystem.read then
      local ok, data = pcall(love.filesystem.read, p)
      if ok and data then return data end
    end
    local f = io.open(p, "rb")
    if not f then return nil end
    local d = f:read("*a"); f:close()
    return d
  end

  local raw = readFn(path)
  if not raw then return nil, "cannot read " .. tostring(path) end
  local data, err = Tiled.parse(raw, path)
  if not data then return nil, err end

  local baseDir = dirOf(path)
  local map = setmetatable({
    path        = path,
    orientation = data.orientation or "orthogonal",
    staggeraxis = data.staggeraxis or "y",
    staggerindex = data.staggerindex or "odd",
    width       = tonumber(data.width) or 0,
    height      = tonumber(data.height) or 0,
    tilewidth   = tonumber(data.tilewidth) or 32,
    tileheight  = tonumber(data.tileheight) or 32,
    infinite    = data.infinite == true,
    tilesets    = {},
    tiles       = {},   -- gid -> { image, quad, tw, th, offsetx, offsety }
    layers      = {},
    objects     = {},
    raw         = data,
  }, Tiled)

  local function loadImage(imgPath)
    if opts.loadImage then return opts.loadImage(imgPath) end
    if love and love.graphics and love.graphics.newImage then
      local bytes = readFn(imgPath)
      if bytes and love.filesystem and love.filesystem.newFileData and love.image and love.image.newImageData then
        local ok, img = pcall(function()
          local fd = love.filesystem.newFileData(bytes, imgPath)
          return love.graphics.newImage(fd)
        end)
        if ok and img then return img end
      end
      local ok2, img2 = pcall(love.graphics.newImage, imgPath)
      if ok2 and img2 then return img2 end
    end
    return { _stub = true, path = imgPath, getWidth = function() return 256 end, getHeight = function() return 256 end }
  end

  local function mkQuad(x, y, w, h, sw, sh)
    if opts.newQuad then return opts.newQuad(x, y, w, h, sw, sh) end
    if love and love.graphics and love.graphics.newQuad then
      return love.graphics.newQuad(x, y, w, h, sw, sh)
    end
    return { x = x, y = y, w = w, h = h, sw = sw, sh = sh }
  end

  -- Build tilesets & GID quad lookup
  for _, ts in ipairs(data.tilesets or {}) do
    local firstgid = tonumber(ts.firstgid) or 1
    local tsDir = baseDir
    if ts.source and ts.source ~= "" then
      local tsPath = normPath(baseDir, ts.source)
      local tsRaw = readFn(tsPath)
      if tsRaw then
        local extTs = Tiled.parse(tsRaw, tsPath)
        if not extTs then
          local ext = (tsPath:match("%.([^%.]+)$") or ""):lower()
          extTs = ext == "lua" and parseLuaTable(tsRaw, tsPath) or Json.decode(tsRaw)
        end
        if type(extTs) == "table" then
          ts = extTs
          tsDir = dirOf(tsPath)
        end
      end
    end

    local tw = tonumber(ts.tilewidth) or map.tilewidth
    local th = tonumber(ts.tileheight) or map.tileheight
    local spacing = tonumber(ts.spacing) or 0
    local margin = tonumber(ts.margin) or 0
    local ox = ts.tileoffset and tonumber(ts.tileoffset.x) or 0
    local oy = ts.tileoffset and tonumber(ts.tileoffset.y) or 0

    local tsRec = { name = ts.name or "tileset", firstgid = firstgid, tilewidth = tw, tileheight = th }
    if ts.image and ts.image ~= "" then
      local imgPath = normPath(tsDir, ts.image)
      local img = loadImage(imgPath)
      tsRec.imagePath = imgPath
      tsRec.image = img
      local iw = tonumber(ts.imagewidth) or (img and img.getWidth and img:getWidth()) or 0
      local ih = tonumber(ts.imageheight) or (img and img.getHeight and img:getHeight()) or 0
      local cols = tonumber(ts.columns) or (iw > 0 and floor((iw - margin * 2 + spacing) / (tw + spacing)) or 1)
      local rows = (ih > 0 and floor((ih - margin * 2 + spacing) / (th + spacing))) or 1
      local count = tonumber(ts.tilecount) or (cols * rows)
      for i = 0, count - 1 do
        local col = i % math.max(1, cols)
        local row = floor(i / math.max(1, cols))
        local qx = margin + col * (tw + spacing)
        local qy = margin + row * (th + spacing)
        map.tiles[firstgid + i] = {
          image = img, quad = mkQuad(qx, qy, tw, th, iw, ih),
          tw = tw, th = th, ox = ox, oy = oy,
        }
      end
    elseif type(ts.tiles) == "table" then
      -- Image collection tileset
      for _, tileDef in ipairs(ts.tiles) do
        if type(tileDef) == "table" and tileDef.image then
          local tid = tonumber(tileDef.id) or 0
          local imgPath = normPath(tsDir, tileDef.image)
          local img = loadImage(imgPath)
          local itw = tonumber(tileDef.imagewidth) or tw
          local ith = tonumber(tileDef.imageheight) or th
          map.tiles[firstgid + tid] = {
            image = img, quad = mkQuad(0, 0, itw, ith, itw, ith),
            tw = itw, th = ith, ox = ox, oy = oy,
          }
        end
      end
    end
    map.tilesets[#map.tilesets + 1] = tsRec
  end

  -- Flatten layers (including nested group layers)
  local function addLayers(list, parentVisible, parentOx, parentOy)
    for _, l in ipairs(list or {}) do
      local vis = parentVisible and (l.visible ~= false)
      local lox = parentOx + (tonumber(l.offsetx) or 0)
      local loy = parentOy + (tonumber(l.offsety) or 0)
      if l.type == "group" then
        addLayers(l.layers, vis, lox, loy)
      elseif l.type == "tilelayer" then
        map.layers[#map.layers + 1] = {
          type = "tilelayer",
          name = l.name or ("Layer " .. (#map.layers + 1)),
          visible = vis,
          opacity = tonumber(l.opacity) or 1,
          width = tonumber(l.width) or map.width,
          height = tonumber(l.height) or map.height,
          offsetx = lox,
          offsety = loy,
          data = type(l.data) == "table" and l.data or nil,
          chunks = type(l.chunks) == "table" and l.chunks or nil,
        }
      elseif l.type == "objectgroup" then
        local objs = {}
        for _, o in ipairs(l.objects or {}) do
          objs[#objs + 1] = o
          map.objects[#map.objects + 1] = o
        end
        map.layers[#map.layers + 1] = {
          type = "objectgroup",
          name = l.name or ("Objects " .. (#map.layers + 1)),
          visible = vis,
          opacity = tonumber(l.opacity) or 1,
          offsetx = lox,
          offsety = loy,
          objects = objs,
        }
      end
    end
  end
  addLayers(data.layers, true, 0, 0)

  return map
end

-- Convert grid (gx, gy) (0-based) to pixel top-center / top-left anchor.
function Tiled:tileToScreen(gx, gy)
  local tw, th = self.tilewidth, self.tileheight
  if self.orientation == "isometric" then
    return (gx - gy) * (tw * 0.5), (gx + gy) * (th * 0.5)
  elseif self.orientation == "staggered" then
    local odd = (self.staggerindex ~= "even")
    local shift = ((gy % 2 == (odd and 1 or 0)) and (tw * 0.5) or 0)
    return gx * tw + shift, gy * (th * 0.5)
  end
  return gx * tw, gy * th
end

-- Draw all visible tile layers (and optionally object outlines) in current LÖVE transform.
function Tiled:draw(opts)
  if not (love and love.graphics) then return end
  opts = opts or {}
  local lg = love.graphics
  local showObjects = opts.showObjects ~= false

  for _, layer in ipairs(self.layers) do
    if layer.visible then
      lg.push()
      lg.translate(layer.offsetx, layer.offsety)
      if layer.type == "tilelayer" then
        lg.setColor(1, 1, 1, layer.opacity)
        local function drawCell(gx, gy, rawGid)
          local gid, fh, fv, fd = decodeGid(rawGid)
          if gid == 0 then return end
          local tile = self.tiles[gid]
          if not tile or not tile.image then return end
          local sx, sy = self:tileToScreen(gx, gy)
          local r, scx, scy, ox, oy = tileTransform(fh, fv, fd, tile.tw, tile.th)
          -- Anchor bottom-left for taller tiles (Tiled convention)
          local dy = self.tileheight - tile.th
          lg.draw(tile.image, tile.quad,
            sx + tile.ox + ox, sy + dy + tile.oy + oy,
            r, scx, scy, ox, oy)
        end

        if layer.data then
          local w = math.max(1, layer.width)
          for idx, rawGid in ipairs(layer.data) do
            if rawGid ~= 0 then
              local z = idx - 1
              drawCell(z % w, floor(z / w), rawGid)
            end
          end
        elseif layer.chunks then
          for _, ch in ipairs(layer.chunks) do
            local cw = math.max(1, tonumber(ch.width) or 16)
            local cx, cy = tonumber(ch.x) or 0, tonumber(ch.y) or 0
            for idx, rawGid in ipairs(ch.data or {}) do
              if rawGid ~= 0 then
                local z = idx - 1
                drawCell(cx + (z % cw), cy + floor(z / cw), rawGid)
              end
            end
          end
        end
      elseif layer.type == "objectgroup" and showObjects then
        for _, o in ipairs(layer.objects) do
          local ox, oy = tonumber(o.x) or 0, tonumber(o.y) or 0
          local ow, oh = tonumber(o.width) or 0, tonumber(o.height) or 0
          if self.orientation == "isometric" then
            local gx, gy = ox / self.tileheight, oy / self.tileheight
            ox, oy = self:tileToScreen(gx, gy)
          end
          lg.setColor(0.35, 0.78, 1.0, 0.25 * layer.opacity)
          if ow > 0 and oh > 0 then
            lg.rectangle("fill", ox, oy, ow, oh)
            lg.setColor(0.35, 0.78, 1.0, 0.85 * layer.opacity)
            lg.rectangle("line", ox, oy, ow, oh)
          else
            lg.setColor(0.35, 0.78, 1.0, 0.95 * layer.opacity)
            lg.circle("fill", ox, oy, 4)
          end
          if o.name and o.name ~= "" then
            lg.print(o.name, ox + 4, oy - 14)
          end
        end
      end
      lg.pop()
    end
  end
  lg.setColor(1, 1, 1, 1)
end

return Tiled
