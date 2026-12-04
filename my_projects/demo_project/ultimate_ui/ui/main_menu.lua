local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")
local widgets = require(ROOT .. ".ui.widgets")

local screen = {
    id = "mainMenu",
    file = "ui/main_menu.lua",
    api = "MainMenu",
    dim = 0.705882,
    widgets = {
        {
            id = "buttons",
            type = "stack",
            size = { 400, 60 },
            spacing = 20,
            pop = {
                delay = 0.18,
                stagger = 0.08,
                duration = 0.4,
            },
            items = {
                {
                    text = "P L A Y",
                    action = "play",
                },
                {
                    text = "S E T T I N G S",
                    action = "settings",
                },
                {
                    text = "E X I T",
                    action = "exit",
                    gapBefore = 15,
                },
            },
        },
        {
            id = "title",
            type = "label",
            text = "{config.title}",
            fontSize = 72,
            relativeTo = "buttons",
            offset = { 0, -150 },
            pop = {
                delay = 0,
                duration = 0.5,
            },
        },
        {
            id = "subtitle",
            type = "label",
            text = "{config.subtitle}",
            fontSize = 34,
            relativeTo = "title",
            offset = { 0, 84 },
            showIf = "config.subtitle",
            pop = {
                delay = 0.1,
                duration = 0.5,
            },
        },
    },
}

return widgets.screenModule(screen)
