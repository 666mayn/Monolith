local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")   -- the library folder (this file lives in src/)
local debuglog = require(ROOT .. ".src.debuglog")
local config = require(ROOT .. ".config")
local audio = require(ROOT .. ".src.audio")

local other_settings = {}

local function setFullscreen(value)
    config.fullscreen = value
    love.window.setFullscreen(value, "desktop")
end

local ROW_DEFS = {
    {
        id = "sfx_volume",
        label = "SFX VOLUME",
        type = "cycle",
        configRef = audio,
        configField = "globalSFXVolume",
        setter = audio.setSFXVolume, -- clamps + applies
        options = {
            { label = "MUTED",   value = 0.00 },
            { label = "QUIET",   value = 0.15 },
            { label = "NORMAL",  value = 0.3 },  -- matches audio.lua default
            { label = "LOUD",    value = 0.6 },
            { label = "LOUDEST", value = 0.98 },
        },
        defaultIndex = 3, -- "NORMAL"
    },
    {
        id = "music_volume",
        label = "MUSIC VOLUME",
        type = "cycle",
        configRef = audio,
        configField = "globalMusicVolume",
        setter = audio.setMusicVolume, -- clamps + updates live source volume
        options = {
            { label = "MUTED",   value = 0.00 },
            { label = "QUIET",   value = 0.2 },
            { label = "NORMAL",  value = 0.4 },  -- matches audio.lua default
            { label = "LOUD",    value = 0.7 },
            { label = "LOUDEST", value = 0.98 },
        },
        defaultIndex = 3, -- "NORMAL"
    },
    {
        id = "screen_shake",
        label = "SCREEN SHAKE",
        type = "cycle",
        configRef = config,
        configField = "screenShakeIntensity",
        options = {
            { label = "OFF",    value = 0.0 },
            { label = "LOW",    value = 0.6 },
            { label = "NORMAL", value = 1.0 },
            { label = "HIGH",   value = 1.6 },
        },
        defaultIndex = 3, -- "NORMAL"
    },
    {
        id = "show_fps",
        label = "SHOW FPS",
        type = "cycle",
        configRef = config,
        configField = "showFPS",
        options = {
            { label = "OFF", value = false },
            { label = "ON",  value = true },
        },
        defaultIndex = 1, -- "OFF"
    },
    {
        id = "fullscreen",
        label = "FULLSCREEN",
        type = "cycle",
        configRef = config,
        configField = "fullscreen",
        setter = setFullscreen,
        options = {
            { label = "OFF", value = false },
            { label = "ON",  value = true },
        },
        defaultIndex = 2, -- "ON" (nobody plays these in a window; conf.lua should start fullscreen too)
    },
}

other_settings.rowOrder = ROW_DEFS

local SAVE_PATH = "ultimate_ui_other_settings.txt"

local selections = {}

local function findDef(id)
    for _, def in ipairs(ROW_DEFS) do
        if def.id == id then return def end
    end
    return nil
end

local function applyRow(def)
    local option = def.options[selections[def.id]]
    if option then
        if def.setter then
            def.setter(option.value)
        else
            def.configRef[def.configField] = option.value
        end
    end
end

local function applyAll()
    for _, def in ipairs(ROW_DEFS) do
        applyRow(def)
    end
end

local function copyDefaults()
    selections = {}
    for _, def in ipairs(ROW_DEFS) do
        selections[def.id] = def.defaultIndex
    end
end

function other_settings.getCurrentLabel(id)
    local def = findDef(id)
    if not def then return "?" end
    local option = def.options[selections[id]]
    return option and option.label or "?"
end

function other_settings.cycle(id)
    local def = findDef(id)
    if not def then return nil end
    local count = #def.options
    selections[id] = (selections[id] % count) + 1
    applyRow(def)
    other_settings.save()
    return other_settings.getCurrentLabel(id)
end

function other_settings.syncFullscreen(on)
    config.fullscreen = not not on
    if selections.fullscreen then selections.fullscreen = on and 2 or 1 end
end

function other_settings.resetToDefaults()
    copyDefaults()
    applyAll()
    other_settings.save()
end

function other_settings.save()
    local lines = {}
    for id, index in pairs(selections) do
        table.insert(lines, id .. "=" .. tostring(index))
    end
    local ok, err = pcall(function()
        love.filesystem.write(SAVE_PATH, table.concat(lines, "\n"))
    end)
    if not ok then
        debuglog.log("other_settings.save() failed: %s", tostring(err))
    end
end

function other_settings.load()
    copyDefaults()
    if not love.filesystem.getInfo(SAVE_PATH) then
        applyAll()
        return
    end
    local ok, contents = pcall(love.filesystem.read, SAVE_PATH)
    if ok and contents then
        for line in contents:gmatch("[^\r\n]+") do
            local id, indexStr = line:match("^([%w_]+)=(%d+)$")
            local index = indexStr and tonumber(indexStr)
            local def = id and findDef(id)
            if def and index and def.options[index] then
                selections[id] = index
            end
        end
    end
    applyAll()
end

function other_settings.init()
    other_settings.load()
end

return other_settings
