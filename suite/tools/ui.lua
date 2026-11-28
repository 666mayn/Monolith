-- suite/tools/ui.lua
-- The UI tool: a live previewer for the ultimate_ui template's menus. It runs the template's own
-- screens (main, pause, settings, keyboard, controller, other, texture filter) with the template's
-- own input code (menu_input), fullscreen, so what you see is what a game using the template gets.
--
--   Alt+1..3   switch tool (the tool bar is hidden while a menu is showing)
--   Esc        back / pause, exactly like the template
--   PLAY       enters the empty "game" screen; Esc there opens the pause menu
--   EXIT       returns to the previous tool (it does not quit Monolith)
--
--   F5         reload the template from disk (picks up edits made in the Code tool)
--
-- ultimate_ui is part of Monolith itself, so the Code tool cannot open it. To change the template,
-- edit ultimate_ui/ui/*.lua (plain data, see ui/widgets.lua) in an outside editor, then press F5 here.
-- The template's own live-reload sandbox (`love . --sandbox`, F11 widget editor) also still works.

local glue = require("suite.glue")
local paths = require("suite.paths")

local UI_TOOL = { id = "ui", title = "UI", fullscreen = false }

local shell
local UI, menu_input, ui_state, ui
local failure        -- traceback string when the template could not start
local ready = false

local function uiScale(h) return math.max(0.5, math.min(2, h / 1080)) end

-- (re)load the template from scratch, so edits made in the Code tool show up
local function boot()
  ready, failure = false, nil
  UI_TOOL.fullscreen = false
  if not love.filesystem.getInfo("ultimate_ui/init.lua") then
    failure = "ultimate_ui/ not found. Copy the template folder next to main.lua."
    return
  end
  paths.install()
  -- forget the previous copy so a re-enter picks up edited files
  for name in pairs(package.loaded) do
    if name == "ultimate_ui" or name:match("^ultimate_ui%.") then package.loaded[name] = nil end
  end
  local wasFullscreen = love.window and love.window.getFullscreen and love.window.getFullscreen()
  local ok, err = xpcall(function()
    UI = require("ultimate_ui")
    UI.init()
    -- the template applies its saved FULLSCREEN row on init; the window mode belongs to the shell,
    -- so put it back and make the row mirror the real state
    if wasFullscreen ~= nil then
      if love.window.getFullscreen() ~= wasFullscreen then love.window.setFullscreen(wasFullscreen, "desktop") end
      if UI.other_settings and UI.other_settings.syncFullscreen then UI.other_settings.syncFullscreen(wasFullscreen) end
    end
    ui = UI.ui
    ui_state = UI.state
    menu_input = UI.menu_input
    menu_input.configure{
      onExit = function() shell.back() end,       -- EXIT leaves the tool, not the app
    }
    ui_state.exitToMainMenu()
  end, debug.traceback)
  if ok then ready, UI_TOOL.fullscreen = true, true else failure = tostring(err) end
end

function UI_TOOL.load(sh) shell = sh end

-- F11 / Alt+Enter in the shell: keep the template's FULLSCREEN row truthful
function UI_TOOL.fullscreenChanged(on)
  if ready and UI.other_settings and UI.other_settings.syncFullscreen then UI.other_settings.syncFullscreen(on) end
end

function UI_TOOL.enter()
  if not ready then boot() end
  if ready then
    ui_state.exitToMainMenu()
    ui.resetPopupAnimation("mainMenu")
  end
end

function UI_TOOL.leave()
  UI_TOOL.fullscreen = false
  if ready and menu_input then pcall(function() require("ultimate_ui.src.keybinds").cancelCapture() end) end
end

function UI_TOOL.update(dt)
  if not ready then return end
  ui_state.update(dt)
  if UI.crt and UI.crt.update then UI.crt.update(dt) end
end

-- the screen on top, by name, with its draw function and cursor field
local function screenTable()
  return {
    textureFilter = { ui.drawTextureFilterMenu, "textureFilterSelection" },
    otherSettings = { ui.drawOtherSettingsMenu, "otherSettingsSelection" },
    controller    = { ui.drawControllerMenu, "controllerSelection" },
    keyboard      = { ui.drawKeyboardMenu, "keyboardSelection" },
    settings      = { ui.drawSettingsMenu, "settingsSelection" },
    pause         = { ui.drawPauseMenu, "pauseSelection" },
    main          = { ui.drawMainMenu, "menuSelection" },
  }
end

function UI_TOOL.draw(x, y, w, h)
  local d, lh = glue.draw, glue.host.lineHeight
  if not ready then
    d.rect(x, y, w, h, { 0.075, 0.08, 0.10, 1 })
    d.text("UI tool - the template could not start", x + 30, y + 30, { 0.95, 0.40, 0.40, 1 })
    love.graphics.setFont(glue.font)
    love.graphics.setColor(0.88, 0.90, 0.95, 1)
    love.graphics.printf(tostring(failure), x + 30, y + 30 + lh * 2, w - 60)
    d.text("Fix the error, then press F5 here to retry.", x + 30, y + h - lh * 2, { 0.5, 0.54, 0.62, 1 })
    return
  end

  local sw, sh = love.graphics.getDimensions()
  local scale = uiScale(sh)
  local mx, my = love.mouse.getPosition()
  if UI.crt and UI.crt.beginFrame then UI.crt.beginFrame() end

  love.graphics.setColor(0.04, 0.045, 0.06, 1)
  love.graphics.rectangle("fill", 0, 0, sw, sh)
  local name = menu_input.getCurrentScreenName()
  local scr = name and screenTable()[name]
  if scr then
    scr[1](sw, sh, ui_state.getState()[scr[2]], mx, my, scale)
  else
    d.text("In game. Esc opens the pause menu.", 24, 24, { 0.6, 0.64, 0.72, 1 })
  end
  if UI.config and UI.config.showFPS and ui.drawFPS then ui.drawFPS(scale) end
  love.graphics.setColor(1, 1, 1, 1)
  if UI.crt and UI.crt.endFrame then UI.crt.endFrame() end

  d.text("UI preview  -  F5 reloads  -  Alt+1..3 switches tool", 10, sh - lh - 6, { 0.5, 0.54, 0.62, 0.8 })
end

function UI_TOOL.status()
  if not ready then return failure and "ultimate_ui failed to start" or "ultimate_ui not started" end
  return "UI preview: " .. (menu_input.getCurrentScreenName() or "game")
end

function UI_TOOL.keypressed(key, sc, isrepeat)
  if key == "f5" and not isrepeat then
    boot()
    if ready then ui_state.exitToMainMenu(); shell.toast("ultimate_ui reloaded", 2, "ok") end
    return
  end
  if ready then menu_input.keypressed(key) end
end

function UI_TOOL.mousepressed(x, y, button)
  if not ready then return end
  local sw, sh = love.graphics.getDimensions()
  menu_input.mousepressed(x, y, button, sw, sh, uiScale(sh))
end

return UI_TOOL
