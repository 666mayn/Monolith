local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")   -- the library folder (this file lives in src/)
local keybinds = require(ROOT .. ".src.keybinds")
local controller = require(ROOT .. ".src.controller")

local input = {}

function input.isDown(id)
    return keybinds.isDown(id) or controller.isDown(id)
end

function input.pressedKey(id, key)
    return keybinds.matches(id, key)
end

function input.pressedButton(id, button)
    return controller.matches(id, button)
end

return input
