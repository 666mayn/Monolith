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
            fontSize = 56,
            offset = { 0, 36 },
        },
        {
            id = "stats",
            type = "stats",
            fontSize = 32,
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
            lineHeight = 44,
            x = 40,
            y = 150,
        },
    },
    static = true,
}

return widgets.screenModule(screen)
