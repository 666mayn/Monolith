local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")   -- the library folder (this file lives in src/)
local debuglog = require(ROOT .. ".src.debuglog")

local controller = {}

local ACTIONS = {
    { id = "placeholder_forward",  label = "PLACEHOLDER FORWARD",  default = "dpup" },
    { id = "placeholder_left",     label = "PLACEHOLDER LEFT",     default = "dpleft" },
    { id = "placeholder_backward", label = "PLACEHOLDER BACKWARD", default = "dpdown" },
    { id = "placeholder_right",    label = "PLACEHOLDER RIGHT",    default = "dpright" },
    { id = "placeholder_jump",     label = "PLACEHOLDER JUMP",     default = "a" },
    { id = "placeholder_action",   label = "PLACEHOLDER ACTION",   default = "x" },
    { id = "placeholder_sprint",   label = "PLACEHOLDER SPRINT",   default = "leftshoulder" },
}

controller.actionOrder = ACTIONS

local RESERVED = { start = true } -- start = pause
local SAVE_PATH = "ultimate_ui_controller.txt"

local bindings = {}
local capturingAction = nil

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
    a = "A", b = "B", x = "X", y = "Y",
    back = "BACK", guide = "GUIDE", start = "START",
    leftstick = "L STICK", rightstick = "R STICK",
    leftshoulder = "LB", rightshoulder = "RB",
    dpup = "D-PAD UP", dpdown = "D-PAD DOWN",
    dpleft = "D-PAD LEFT", dpright = "D-PAD RIGHT",
}

function controller.getButton(id) return bindings[id] end

function controller.isDown(id)
    local button = bindings[id]
    if not button then return false end
    for _, joystick in ipairs(love.joystick.getJoysticks()) do
        if joystick:isGamepad() and joystick:isGamepadDown(button) then return true end
    end
    return false
end

function controller.matches(id, button)
    return bindings[id] ~= nil and bindings[id] == button
end

function controller.getDisplayName(id)
    local button = bindings[id]
    if not button then return "UNBOUND" end
    return DISPLAY_NAMES[button] or string.upper(button)
end

function controller.getCapturingAction() return capturingAction end
function controller.isCapturing() return capturingAction ~= nil end

function controller.startCapture(id)
    if findDef(id) then capturingAction = id end
end

function controller.cancelCapture() capturingAction = nil end

function controller.handleGamepadPressed(button)
    if not capturingAction then return false end
    if button == "start" then
        capturingAction = nil
        return true
    end
    if RESERVED[button] then return true end

    for _, def in ipairs(ACTIONS) do
        if def.id ~= capturingAction and bindings[def.id] == button then
            bindings[def.id] = bindings[capturingAction] -- swap
        end
    end
    bindings[capturingAction] = button
    capturingAction = nil
    controller.save()
    return true
end

function controller.resetToDefaults()
    copyDefaults()
    capturingAction = nil
    controller.save()
end

function controller.save()
    local lines = {}
    for _, def in ipairs(ACTIONS) do
        table.insert(lines, def.id .. "=" .. tostring(bindings[def.id]))
    end
    local ok, err = pcall(love.filesystem.write, SAVE_PATH, table.concat(lines, "\n"))
    if not ok then debuglog.log("controller.save() failed: %s", tostring(err)) end
end

local VALID_BUTTON = {}
for b in ("a b x y back guide start leftstick rightstick leftshoulder rightshoulder dpup dpdown dpleft dpright"):gmatch("%S+") do
    VALID_BUTTON[b] = true
end

function controller.load()
    copyDefaults()
    if not love.filesystem.getInfo(SAVE_PATH) then return end
    local ok, contents = pcall(love.filesystem.read, SAVE_PATH)
    if not ok or not contents then return end
    for line in contents:gmatch("[^\r\n]+") do
        local id, button = line:match("^([%w_]+)=(.+)$")
        if id and button and findDef(id) and not RESERVED[button] and VALID_BUTTON[button] then
            bindings[id] = button
        end
    end
    local seen = {}
    for _, def in ipairs(ACTIONS) do
        local b = bindings[def.id]
        if b ~= nil then
            if seen[b] then bindings[def.id] = def.default; b = def.default end
            if b ~= nil then seen[b] = true end
        end
    end
end

function controller.init()
    controller.load()
end

return controller
