-- tests/test_ui_selection_visibility.lua : bug 6 -- selection highlight only with a gamepad . texlua tests/test_ui_selection_visibility.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local pads, mx, my = {}, 5, 5
love = { graphics = setmetatable({}, {__index=function() return function() end end}),
  joystick = { getJoysticks = function() return pads end },
  mouse = { getPosition = function() return mx, my end } }
package.preload["ultimate_ui.fonts"]=function() return {get=function() end} end
package.preload["ultimate_ui.src.fonts"]=package.preload["ultimate_ui.fonts"]
package.preload["ultimate_ui.ui.background"]=function() return {} end
package.preload["ultimate_ui.config"]=function() return {} end
local h = require("ultimate_ui.ui.helpers")
local function chk(n, c) print((c and "ok   " or "FAIL ") .. n) end
chk("no pad, idle mouse: hidden", h.selectionVisible() == false)
chk("mouse moved: still hidden", (function() mx = 50 return h.selectionVisible() == false end)())
pads[1] = { isGamepad = function() return true end }
chk("gamepad connected: visible", h.selectionVisible() == true)
pads[1] = { isGamepad = function() return false end }
chk("non-gamepad joystick: hidden", h.selectionVisible() == false)
