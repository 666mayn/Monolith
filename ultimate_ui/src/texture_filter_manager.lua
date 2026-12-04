local M = {}

local SAVE_FILE = "ultimate_ui_texture_filter_choice.txt"

local defs = {
    { id = "sharp",  name = "Sharp (Nearest)", min = "nearest", mag = "nearest" },
    { id = "smooth", name = "Smooth (Linear)", min = "linear",  mag = "linear"  },
    { id = "hybrid", name = "Hybrid",          min = "linear",  mag = "nearest" },
}

local DEFAULT_INDEX = 1 -- SHARP

local activeIndex = DEFAULT_INDEX
local tracked = setmetatable({}, { __mode = "k" }) -- weak keys: [drawable] = true

local function applyToDrawable(obj)
    local def = defs[activeIndex]
    if obj and obj.setFilter then
        pcall(obj.setFilter, obj, def.min, def.mag)
    end
end

local function applyAll()
    local def = defs[activeIndex]
    love.graphics.setDefaultFilter(def.min, def.mag)
    for obj in pairs(tracked) do applyToDrawable(obj) end
end

local function save()
    pcall(love.filesystem.write, SAVE_FILE, defs[activeIndex].id)
end

function M.init()
    local wanted = DEFAULT_INDEX
    if love.filesystem.getInfo(SAVE_FILE) then
        local ok, saved = pcall(love.filesystem.read, SAVE_FILE)
        if ok and saved then
            saved = saved:match("^%s*(.-)%s*$")
            for i, d in ipairs(defs) do
                if d.id == saved then wanted = i break end
            end
        end
    end
    activeIndex = wanted
    applyAll()
end

function M.track(obj)
    if obj then
        tracked[obj] = true
        applyToDrawable(obj)
    end
    return obj
end

function M.newImage(...)
    return M.track(love.graphics.newImage(...))
end

function M.newCanvas(...)
    return M.track(love.graphics.newCanvas(...))
end

function M.getOptions()     return defs end
function M.getActiveIndex() return activeIndex end
function M.getActive()      return defs[activeIndex] end

function M.select(i)
    if not defs[i] then return false end
    activeIndex = i
    applyAll()
    save()
    return true
end

function M.cycle()
    return M.select(activeIndex % #defs + 1)
end

return M
