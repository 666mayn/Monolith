local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")   -- the library folder (this file lives in src/)
local debuglog = require(ROOT .. ".src.debuglog")
local audio = require(ROOT .. ".src.audio")

local DIR = (ROOT:gsub("%.", "/")) .. "/sounds"   -- from the game root, e.g. "ultimate_ui/sounds"

local EXTENSIONS = { "ogg", "mp3", "wav" }

local SLOTS = {
    ui      = { "ui",      "example_ui" },
    loading = { "loading", "example_loading" },
    intro   = { "intro",   "example_intro" },
}

local sounds = { dir = DIR }

local SLOT_ORDER = { "ui", "loading", "intro" }

local found = {}            -- slot -> path, or nil when nothing was found
local scanned = false       -- the folder is scanned on first use (or by refresh())
local loadingInstance = nil -- the playing loading Source, so it can be stopped
local introInstance = nil   -- the playing intro Source, so it can be stopped

local function folderIndex()
    local index = {}
    if love.filesystem.getInfo(DIR, "directory") then
        for _, name in ipairs(love.filesystem.getDirectoryItems(DIR)) do
            index[name:lower()] = name
        end
    end
    return index
end

function sounds.refresh()
    audio.clearSFXCache()
    found = {}
    scanned = true
    local index = folderIndex()

    for _, slot in ipairs(SLOT_ORDER) do
        local names = SLOTS[slot]
        for _, base in ipairs(names) do
            for _, ext in ipairs(EXTENSIONS) do
                local real = index[base .. "." .. ext]
                if real and not found[slot] then
                    found[slot] = DIR .. "/" .. real
                end
            end
            if found[slot] then break end
        end

        if found[slot] then
            debuglog.log("sounds: %s sound = %s", slot, found[slot])
        else
            debuglog.log("sounds: no %s sound in %s/ (drop %s.ogg or %s.mp3 there) -- staying silent",
                slot, DIR, names[1], names[1])
        end
    end
    return sounds
end

local function ensureScanned()
    if not scanned then sounds.refresh() end
end

function sounds.path(slot)
    ensureScanned()
    return found[slot]
end

function sounds.playUI()
    ensureScanned()
    if found.ui then audio.playSFX(found.ui) end
end

function sounds.playLoading()
    ensureScanned()
    sounds.stopLoading()
    if found.loading then
        loadingInstance = audio.playSFX(found.loading)
    end
    return loadingInstance
end

function sounds.stopLoading()
    if loadingInstance then
        loadingInstance:stop()
        loadingInstance = nil
    end
end

function sounds.playIntro()
    ensureScanned()
    sounds.stopIntro()
    if found.intro then
        introInstance = audio.playSFX(found.intro)
    end
    return introInstance
end

function sounds.stopIntro()
    if introInstance then
        introInstance:stop()
        introInstance = nil
    end
end

function sounds.loadingDuration(fallback)
    ensureScanned()
    local duration = found.loading and audio.getSFXDuration(found.loading)
    if duration and duration > 0 then return duration end
    return fallback or 2.0
end

return sounds
