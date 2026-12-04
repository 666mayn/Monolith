local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")
local widgets = require(ROOT .. ".ui.widgets")

local screen = {
    id     = "hud",
    file   = "ui/hud_screen.lua",
    api    = "Hud",
    static = true,
    widgets = {
        { id = "title", type = "label", text = "{config.title}",
          fontSize = 60, offset = { 0, 50 } },

        { id = "stats", type = "stats", x = 40, y = 140, lineHeight = 40, fontSize = 30,
          items = { {}, {}, {}, {}, {}, {}, {}, {} } },
    },
}

return widgets.screenModule(screen)
