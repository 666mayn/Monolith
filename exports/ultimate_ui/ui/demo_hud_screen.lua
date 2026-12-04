local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")
local widgets = require(ROOT .. ".ui.widgets")

local screen = {
    id = "hud",
    file = "ui/hud_screen.lua",
    api = "Hud",
    widgets = {
        {
            id = "title",
            type = "label",
            text = "{config.title}",
            fontSize = 60,
            offset = { 0, 50 },
        },
        {
            id = "stats",
            type = "stats",
            fontSize = 30,
            items = {
                {},
                {},
                {},
                {},
                {},
                {},
                {},
                {},
            },
            lineHeight = 40,
            x = 40,
            y = 140,
        },
    },
    static = true,
}

return widgets.screenModule(screen)
