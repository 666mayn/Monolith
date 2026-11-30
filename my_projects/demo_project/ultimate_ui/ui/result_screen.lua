-- ultimate_ui/ui/result_screen.lua  (screen "resultMenu")
-- The end-of-run screen of Gem Run: "YOU GOT THEM ALL" / "GAME OVER" with the score underneath and two
-- buttons. A normal Ultimate UI widget screen, same format as pause_menu.lua, so it looks like the rest
-- of the menus (shared background, fonts, button shape, pop-in) and follows every theme / font setting.
--
-- The two texts are LIVE bindings: {game.resultTitle} and {game.resultLine} read fields that
-- the demo's main.lua sets on the Game module just before this screen opens (see widgets.lua: a text may
-- contain {module.field}). Edit the buttons or the look by hand, or in the UI editor like any other page.
-- Row order == selection index: row 1 = PLAY AGAIN, row 2 = EXIT TO MENU (main.lua handles the actions).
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
