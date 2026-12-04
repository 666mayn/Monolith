local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")
local widgets = require(ROOT .. ".ui.widgets")

local screen = {
    id   = "resultMenu",
    file = "ui/result_screen.lua",
    api  = "ResultMenu",
    dim  = 180 / 255,
    widgets = {
        { id = "buttons", type = "stack", size = { 400, 60 }, spacing = 20,
          pop = { delay = 0.3, stagger = 0.08, duration = 0.4 },
          items = {
              { text = "PLAY AGAIN",   action = "again" },
              { text = "EXIT TO MENU", action = "menu" },
          } },

        { id = "title", type = "label", text = "{game.resultTitle}",
          fontSize = 64, relativeTo = "buttons", offset = { 0, -170 },
          pop = { delay = 0, duration = 0.5 } },

        { id = "subtitle", type = "label", text = "{game.resultLine}",
          fontSize = 30, relativeTo = "title", offset = { 0, 90 },
          pop = { delay = 0.15, duration = 0.5 } },
    },
}

return widgets.screenModule(screen)
