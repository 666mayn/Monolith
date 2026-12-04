local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")   -- the library folder (this file lives in src/)
local fonts = {}

local FONT_DIR = (ROOT:gsub("%.", "/")) .. "/fonts"
local MAX_DEPTH = 6
local availableFontSizes = {12, 14, 16, 18, 20, 24, 30, 36, 42, 48, 52, 60, 72, 96}

local registry                 -- list of { path, rel, stem, family, keys = {...} }, built lazily
local lookupTable              -- lower-case name -> entry
local sizeCache = {}           -- [path][size] = Font
local runtimeDefault           -- set by fonts.setDefault
local runtimeRoles = {}        -- set by fonts.setRole  (role -> name)
local runtimeUniform           -- set by fonts.setUniform: a name, false = "off" (ignore ui/all_fonts.lua), nil = use the file
local uniformFile              -- contents of ui/all_fonts.lua, loaded once (false = none)
local warned = {}

local function isFontFile(name)
    local n = name:lower()
    return n:match("%.ttf$") or n:match("%.otf$")
end

local function norm(s) return (s:lower():gsub("[^%w]", "")) end

local function warnOnce(fmt, ...)
    local msg = string.format(fmt, ...)
    if warned[msg] then return end
    warned[msg] = true
    local ok, debuglog = pcall(require, ROOT .. ".src.debuglog")
    if ok and debuglog.warn then debuglog.warn("%s", msg) else print("[ultimate_ui] " .. msg) end
end

local configTable
local function config()
    if not configTable then
        local ok, c = pcall(require, ROOT .. ".config")
        configTable = ok and type(c) == "table" and c or {}
    end
    return configTable
end

local function scan(dir, rel, depth, out)
    local items = love.filesystem.getDirectoryItems(dir)
    table.sort(items)
    for _, name in ipairs(items) do
        local full = dir .. "/" .. name
        local info = love.filesystem.getInfo(full)
        if info and info.type == "directory" and depth < MAX_DEPTH then
            scan(full, rel .. name .. "/", depth + 1, out)
        elseif info and info.type == "file" and isFontFile(name) then
            local stem = name:gsub("%.[^.]+$", "")
            local folder = rel:match("([^/]+)/$")                -- nearest folder, nil at the top
            out[#out + 1] = {
                path = full, rel = rel .. name, file = name, stem = stem,
                folder = folder, family = folder and folder:gsub("^[Ff][Oo][Nn][Tt][_%-%s]+", "") or stem,
            }
        end
    end
end

local PLAIN = { "regular", "classic", "normal", "book", "medium", "roman" }
local function mainOf(list, familyKey)
    local best, bestScore
    for _, e in ipairs(list) do
        local s = norm(e.stem)
        local score = 1000 + #s
        if s == familyKey then score = 0
        else
            for _, p in ipairs(PLAIN) do
                if s:find(p, 1, true) then score = math.min(score, 100 + #s) end
            end
        end
        if not best or score < bestScore then best, bestScore = e, score end
    end
    return best
end

local function build()
    registry, lookupTable = {}, {}
    if not love.filesystem.getInfo(FONT_DIR) then return end
    scan(FONT_DIR, "", 0, registry)

    local families, order = {}, {}
    for _, e in ipairs(registry) do
        local fk = norm(e.family)
        if not families[fk] then families[fk] = {} order[#order + 1] = fk end
        table.insert(families[fk], e)

        local function add(key, force)
            key = key:lower()
            if force or lookupTable[key] == nil then lookupTable[key] = e end
        end
        add(e.rel, true)                       -- "font_x/File.ttf"
        add(e.file, false)                     -- "File.ttf"   (first wins if two folders share a name)
        add(e.stem, false)                     -- "File"
        if e.folder then add(e.folder .. "/" .. e.stem, false) end
    end
    for _, fk in ipairs(order) do
        local list = families[fk]
        local main = mainOf(list, fk)
        local e0 = list[1]
        for _, k in ipairs({ e0.family, e0.folder or e0.family, fk }) do
            local key = k:lower()
            if lookupTable[key] == nil then lookupTable[key] = main end
        end
        main.isMain = true
    end
end

local function ensure() if not registry then build() end end

function fonts.list()
    ensure()
    local out = {}
    for _, e in ipairs(registry) do
        local name = (e.isMain and e.family or e.stem):lower()
        out[#out + 1] = { name = name, path = e.path, family = e.family, file = e.file, main = e.isMain or false }
    end
    return out
end

function fonts.resolve(name)
    if name == nil or name == "" then return nil end
    ensure()
    local e = lookupTable[tostring(name):lower()] or lookupTable[tostring(name):lower():gsub("%.[^./]+$", "")]
    return e and e.path or nil
end

function fonts.path()
    ensure()
    local wanted = runtimeDefault or config().font
    if wanted then
        local p = fonts.resolve(wanted)
        if p then return p end
        warnOnce("font \"%s\" was not found under %s/ (see UI.fonts.list()) -- using the first font found instead", tostring(wanted), FONT_DIR)
    end
    return registry[1] and registry[1].path or nil
end

local FALLBACK = { row = "button", subtitle = "title", hud = "stat" }
local ROLES = { "title", "subtitle", "button", "row", "hint", "stat", "hud", "body" }
local isRole = {}
for _, r in ipairs(ROLES) do isRole[r] = true end

function fonts.rolePath(role)
    local guard = 0
    while role and guard < 3 do
        guard = guard + 1
        local name = runtimeRoles[role]
        if name == nil then
            local roles = config().fontRoles
            name = type(roles) == "table" and roles[role] or nil
        end
        if name then
            local p = fonts.resolve(name)
            if p then return p end
            warnOnce("fontRoles.%s = \"%s\" was not found under %s/ -- using the project font", role, tostring(name), FONT_DIR)
            break
        end
        role = FALLBACK[role]
    end
    return fonts.path()
end

function fonts.setDefault(name) runtimeDefault = name end
function fonts.setRole(role, name) runtimeRoles[role] = name end

function fonts.uniform()
    if runtimeUniform ~= nil then return runtimeUniform or nil end
    if uniformFile == nil then
        uniformFile = false
        local ok, found = pcall(require, ROOT .. ".ui.all_fonts")
        if ok and type(found) == "table" and type(found.font) == "string" and found.font ~= "" then
            uniformFile = found.font
        elseif not ok and not tostring(found):find("not found", 1, true) then
            print("[ultimate_ui] ui/all_fonts.lua could not be loaded: " .. tostring(found))
        end
    end
    return uniformFile or nil
end

function fonts.setUniform(name) runtimeUniform = name end

local function uniformPath()
    local name = fonts.uniform()
    if not name then return nil end
    local p = fonts.resolve(name)
    if not p then
        warnOnce("all-fonts override \"%s\" was not found under %s/ (see UI.fonts.list()) -- ignoring it", tostring(name), FONT_DIR)
    end
    return p
end

local meta = setmetatable({}, { __mode = "k" })   -- Font -> { path =, size = }  (for centering, below)

local function make(path, size)
    if path then
        local ok, font = pcall(love.graphics.newFont, path, size)
        if ok then meta[font] = { path = path, size = size } return font end
    end
    local font = love.graphics.newFont(size)
    meta[font] = { size = size }
    return font
end

function fonts.new(size) return make(fonts.path(), size) end

local function cached(path, size)
    local key = path or "<builtin>"
    local bySize = sizeCache[key]
    if not bySize then bySize = {} sizeCache[key] = bySize end
    local f = bySize[size]
    if not f then f = make(path, size) bySize[size] = f end
    return f
end

function fonts.load()
    registry, lookupTable, sizeCache, warned = nil, nil, {}, {}
    local paths, seen = { fonts.path() or false }, {}
    for _, role in ipairs(ROLES) do
        paths[#paths + 1] = fonts.rolePath(role) or false
    end
    for _, p in ipairs(paths) do
        if not seen[p] then
            seen[p] = true
            for _, size in ipairs(availableFontSizes) do cached(p or nil, size) end
        end
    end
end

local function snap(requestedSize)
    requestedSize = math.floor(requestedSize)
    local best = availableFontSizes[1]
    for _, size in ipairs(availableFontSizes) do
        if size <= requestedSize then best = size else break end
    end
    return best
end

function fonts.get(requestedSize, face, explicit, ignoreUniform)
    if not registry then build() end
    local path
    if explicit then
        path = fonts.resolve(explicit)
        if not path then
            warnOnce("font \"%s\" was not found under %s/ -- using the role / project font", tostring(explicit), FONT_DIR)
        end
    end
    if not path and face then
        local roles = config().fontRoles
        if isRole[face] or runtimeRoles[face] ~= nil or (type(roles) == "table" and roles[face] ~= nil) then
            path = fonts.rolePath(face)
        else
            path = fonts.resolve(face)
        end
    end
    path = path or fonts.path()
    if not ignoreUniform then path = uniformPath() or path end     -- the all-fonts override beats everything
    return cached(path, snap(requestedSize))
end

function fonts.sizes() return availableFontSizes end

local capCache = setmetatable({}, { __mode = "k" })

function fonts.capCenter(font)
    local c = capCache[font]
    if c then return c end
    c = font:getHeight() / 2                               -- fallback: middle of the line box
    local m = meta[font]
    if m then
        local ok, value = pcall(function()
            local r = m.path and love.font.newRasterizer(m.path, m.size) or love.font.newRasterizer(m.size)
            local g = r:getGlyphData("H")
            local _, bearingY = g:getBearing()
            local ascent, rAscent = font:getAscent(), r:getAscent()
            local scale = (rAscent and rAscent > 0) and (ascent / rAscent) or 1   -- high-DPI safe
            return ascent - (bearingY - g:getHeight() / 2) * scale
        end)
        if ok and type(value) == "number" and value > 0 and value < font:getHeight() * 1.5 then c = value end
    end
    capCache[font] = c
    return c
end

local function nudge(font)
    local m = meta[font]
    local t = config().fontNudge
    if not (m and m.path and type(t) == "table") then return 0 end
    for name, amount in pairs(t) do
        if fonts.resolve(name) == m.path and type(amount) == "number" then return amount * m.size end
    end
    return 0
end

function fonts.textY(boxY, boxH, font)
    font = font or love.graphics.getFont()
    return math.floor(boxY + boxH / 2 - fonts.capCenter(font) + nudge(font) + 0.5)
end

function fonts.getAll()
    local out, path = {}, fonts.path()
    for _, size in ipairs(availableFontSizes) do out[size] = cached(path, size) end
    return out
end

return fonts
