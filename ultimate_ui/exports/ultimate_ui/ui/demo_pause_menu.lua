local ROOT = (...):match("^(.*)%.[^.]+%.[^.]+$")
local widgets = require(ROOT .. ".ui.widgets")

local screen = {
    id = "pauseMenu",
    file = "ui/pause_menu.lua",
    api = "PauseMenu",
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
                    text = "RESUME",
                    action = "resume",
                },
                {
                    text = "SETTINGS",
                    action = "settings",
                },
                {
                    text = "EXIT TO MENU",
                    action = "exit_to_menu",
                },
            },
        },
        {
            id = "title",
            type = "label",
            text = "PAUSED",
            fontSize = 60,
            relativeTo = "buttons",
            offset = { 0, -100 },
            pop = {
                delay = 0,
                duration = 0.5,
            },
        },
    },
}

return widgets.screenModule(screen)
