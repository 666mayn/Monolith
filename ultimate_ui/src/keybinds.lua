local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")   -- the library folder (this file lives in src/)
local debuglog = require(ROOT .. ".src.debuglog")

local keybinds = {}

local ACTIONS = {
    { id = "placeholder_forward",  label = "PLACEHOLDER FORWARD",  default = "w" },
    { id = "placeholder_left",     label = "PLACEHOLDER LEFT",     default = "a" },
    { id = "placeholder_backward", label = "PLACEHOLDER BACKWARD", default = "s" },
    { id = "placeholder_right",    label = "PLACEHOLDER RIGHT",    default = "d" },
    { id = "placeholder_jump",     label = "PLACEHOLDER JUMP",     default = "space" },
    { id = "placeholder_action",   label = "PLACEHOLDER ACTION",   default = "e" },
    { id = "placeholder_sprint",   label = "PLACEHOLDER SPRINT",   default = "lshift" },
}

keybinds.actionOrder = ACTIONS

local RESERVED = { escape = true }
local SAVE_PATH = "ultimate_ui_keybinds.txt"

local bindings = {}          -- id -> key
local capturingAction = nil  -- id currently waiting for a key press, or nil

local function findDef(id)
    for _, def in ipairs(ACTIONS) do
        if def.id == id then return def end
    end
    return nil
end

local function copyDefaults()
    bindings = {}
    for _, def in ipairs(ACTIONS) do bindings[def.id] = def.default end
end

local DISPLAY_NAMES = {
    space = "SPACE", lshift = "L SHIFT", rshift = "R SHIFT",
    lctrl = "L CTRL", rctrl = "R CTRL", lalt = "L ALT", ralt = "R ALT",
    ["return"] = "ENTER", tab = "TAB", backspace = "BACKSPACE",
    up = "UP", down = "DOWN", left = "LEFT", right = "RIGHT",
    ["-"] = "MINUS", ["="] = "EQUALS",
}

function keybinds.getKey(id) return bindings[id] end

function keybinds.isDown(id)
    local key = bindings[id]
    return key ~= nil and love.keyboard.isDown(key)
end

function keybinds.matches(id, key)
    return bindings[id] ~= nil and bindings[id] == key
end

function keybinds.getDisplayName(id)
    local key = bindings[id]
    if not key then return "UNBOUND" end
    return DISPLAY_NAMES[key] or string.upper(key)
end

function keybinds.getCapturingAction() return capturingAction end
function keybinds.isCapturing() return capturingAction ~= nil end

function keybinds.startCapture(id)
    if findDef(id) then capturingAction = id end
end

function keybinds.cancelCapture() capturingAction = nil end

function keybinds.handleKeyPressed(key)
    if not capturingAction then return false end
    if key == "escape" then
        capturingAction = nil
        return true
    end
    if RESERVED[key] then return true end

    for _, def in ipairs(ACTIONS) do
        if def.id ~= capturingAction and bindings[def.id] == key then
            bindings[def.id] = bindings[capturingAction] -- swap
        end
    end
    bindings[capturingAction] = key
    capturingAction = nil
    keybinds.save()
    return true
end

function keybinds.resetToDefaults()
    copyDefaults()
    capturingAction = nil
    keybinds.save()
end

function keybinds.save()
    local lines = {}
    for _, def in ipairs(ACTIONS) do
        table.insert(lines, def.id .. "=" .. tostring(bindings[def.id]))
    end
    local ok, err = pcall(love.filesystem.write, SAVE_PATH, table.concat(lines, "\n"))
    if not ok then debuglog.log("keybinds.save() failed: %s", tostring(err)) end
end

local function validKey(key)
    if not (love.keyboard and love.keyboard.isDown) then return true end
    return (pcall(love.keyboard.isDown, key))
end

function keybinds.load()
    copyDefaults()
    if not love.filesystem.getInfo(SAVE_PATH) then return end
    local ok, contents = pcall(love.filesystem.read, SAVE_PATH)
    if not ok or not contents then return end
    for line in contents:gmatch("[^\r\n]+") do
        local id, key = line:match("^([%w_]+)=(.+)$")
        if id and key and findDef(id) and not RESERVED[key] and validKey(key) then
            bindings[id] = key
        end
    end
    local seen = {}
    for _, def in ipairs(ACTIONS) do
        local k = bindings[def.id]
        if k ~= nil then
            if seen[k] then bindings[def.id] = def.default; k = def.default end
            if k ~= nil then seen[k] = true end
        end
    end
end

function keybinds.init()
    keybinds.load()
end

return keybinds
