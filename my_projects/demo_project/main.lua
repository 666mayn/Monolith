-- main.lua : "Gem Run", the demo project that ships with Monolith.
--
-- You are reading a real, runnable LOVE2D game. Nothing here is locked or fake: edit it, break it,
-- run it. (To get the original back, copy the folder again from your Monolith download.)
-- main.lua is the app shell: it wires the game into the Ultimate UI template (ultimate_ui/), which
-- draws every menu and the HUD. game.lua is the world.
--
-- ============================== A FIVE MINUTE TOUR ==============================
--
--  1. CODE  (Alt+1, you are here)
--     * Press F5. Monolith saves your files and runs this game in its own window. Whatever the
--       game prints shows up in the Console panel below.   Ctrl+F5 restarts it, Shift+F5 stops it.
--     * Open game.lua (Ctrl+P, type "game") and change PLAYER_SPEED or LIVES in the TUNING block.
--       Press Ctrl+F5 and feel the difference.
--
--  2. ERRORS  (still the Code tool)
--     * Set BREAK_ON_PURPOSE below to true and press F5. The game dies at once and the Console
--       shows a red "main.lua:NN: ..." line. Click it (or press F8) and Monolith jumps straight
--       to the failing line. Set the flag back to false when you are done.
--
--  3. MAP  (Alt+2)
--     * The game builds its level from maps/demo_level.lua, which is made in the Map tool.
--       Move a wall, add a gem (entity: pickup), add a second enemy_spawn.
--     * Each entity has props: an enemy_spawn with enemy = "guard" patrols the waypoints that
--       have route = "patrol" (they walk them in "order"); any other enemy type wanders.
--     * Press Ctrl+S to save the map, go back to Code (Alt+1) and press Ctrl+F5.
--     * Ctrl+G exports a copy of the saved map to levels/.
--
--  4. UI  (Alt+3)
--     * This game uses the Ultimate UI template for everything on screen that is not the level:
--       the main menu, the pause menu, Settings (keys, controller, options, textures), the HUD
--       (title + gems / score / lives / time) and the end-of-run screen. There is no hand-drawn UI here.
--     * Press F11 to edit the menus on screen, then Ctrl+Shift+E to export. The files land in this
--       project's ultimate_ui/ui/ folder (main_menu.lua, pause_menu.lua, hud_screen.lua ...), which
--       are the very files this game loads: restart the game (Ctrl+F5) and your edits are in it.
--     * The game's own title and tagline are set below with UI.configure.
--       ultimate_ui/ui/result_screen.lua (the end-of-run page) is edited by hand.
--
--  5. BUILD  (Alt+4)
--     * Packs this project into build/demo_project/demo_project.love, a game anyone with LOVE
--       can run. Look at the packed / left-out lists first, then press B.
--
-- ================================================================================

-- Hot reload: while Monolith runs this game (F5), saving a .lua file swaps the new code in live.
-- Does nothing outside Monolith (the agent lives in Monolith, not in this project). Keep this line first.
pcall(require, "hotagent")

local Game = require("game")

-- Tour step 2: flip this to true and press F5 to see how Monolith reports a crash.
local BREAK_ON_PURPOSE = false

------------------------------------------------------------ Ultimate UI wiring --

-- The template asks for "ultimate_ui.ui_state", "ultimate_ui.audio" ... but those files live in
-- ultimate_ui/src/. This fallback searcher (the same one Monolith's own UI tool installs) loads
-- them from there. Real files always win.
local function installUIPaths()
  local loaders = package.loaders or package.searchers
  table.insert(loaders, 3, function(name)
    local lib, sub = name:match("^(.-)%.([%w_]+)$")
    if not lib or lib:find("%.src$") then return nil end
    local dir = lib:gsub("%.", "/")
    if love.filesystem.getInfo(dir .. "/src/" .. sub .. ".lua") then
      return function() return require(lib .. ".src." .. sub) end
    end
  end)
end

local UI, ui, ui_state, menu_input, input, crt, sounds, resultMenu

local phase = "menu"          -- "menu" (the template's main menu) | "play" | "result"
local level, loadError        -- the parsed map, or the reason it could not be read
local world                   -- the run in progress (see Game.new)
local resultSel = 1           -- cursor row on the end-of-run screen (gamepad)

local function uiScale()
  local _, h = love.graphics.getDimensions()
  return math.max(0.5, math.min(2, h / 1080))
end

-- The end-of-run screen reads its two texts from fields on Game ({game.resultTitle} in
-- ultimate_ui/ui/result_screen.lua).
local function showResult(title, line)
  Game.resultTitle, Game.resultLine = title, line
  phase, resultSel = "result", 1
  ui.resetPopupAnimation("resultMenu")
end

-- (re)read the map from disk and start a fresh run, straight away: no loading screen, no
-- "press space". Reading it here, not once at startup, means a map you just saved in the Map
-- tool is picked up on every play / restart.
local function startRun()
  level, loadError = Game.load()
  ui_state.enterPlayScreen()
  if level then
    world = Game.new(level)
    phase = "play"
  else
    world = nil
    showResult("COULD NOT LOAD THE MAP", tostring(loadError))
  end
end

local function toMenu()
  world, phase = nil, "menu"
  ui_state.exitToMainMenu()
  ui.resetPopupAnimation("mainMenu")
end

function love.load()
  installUIPaths()
  UI = require("ultimate_ui")
  UI.configure{ title = "G E M   R U N", subtitle = "collect every gem", version = "monolith demo" }

  -- the template applies its saved FULLSCREEN row on init; this demo starts windowed (conf.lua), so
  -- put the window mode back and make the row tell the truth. The row still works from Settings.
  local wasFullscreen = love.window.getFullscreen()
  UI.init()
  if love.window.getFullscreen() ~= wasFullscreen then love.window.setFullscreen(wasFullscreen, "desktop") end
  UI.other_settings.syncFullscreen(wasFullscreen)

  ui, ui_state, menu_input, input = UI.ui, UI.state, UI.menu_input, UI.input
  crt, sounds = UI.crt, UI.sounds
  resultMenu = require("ultimate_ui.ui.result_screen")

  menu_input.configure({
    onPlay       = startRun,                                        -- PLAY: straight into the game
    onResume     = function() ui_state.getState().gamePaused = false end,
    onExitToMenu = toMenu,
    onExit       = function() love.event.quit() end,
  })
  toMenu()
end

-- which way the keys are steering: x right is +1, y UP is +1 (the map's y axis points up).
-- The movement keys are the ones in Settings > Keyboard (rebind them there); the arrow keys always work too.
local function steer()
  local down = love.keyboard.isDown
  local dx = ((input.isDown("placeholder_right") or down("right")) and 1 or 0)
           - ((input.isDown("placeholder_left") or down("left")) and 1 or 0)
  local dy = ((input.isDown("placeholder_forward") or down("up")) and 1 or 0)
           - ((input.isDown("placeholder_backward") or down("down")) and 1 or 0)
  return dx, dy
end

function love.update(dt)
  if BREAK_ON_PURPOSE then
    local oops = nil
    oops.boom = 1                         -- indexing nil: a real runtime error for the Console to report
  end
  ui_state.update(dt)
  crt.update(dt)
  if phase == "play" and not menu_input.getCurrentScreenName() and not menu_input.isCapturing() then
    local dx, dy = steer()
    Game.update(world, math.min(dt, 1 / 20), dx, dy)     -- cap dt so a hiccup never lets you tunnel through a wall
    if world.status == "won" then
      showResult("YOU GOT THEM ALL", ("score %d   -   %.1f seconds"):format(world.score, world.time))
    elseif world.status == "lost" then
      showResult("GAME OVER", ("score %d   -   %d gems still out there"):format(world.score, Game.gemsLeft(world)))
    end
  end
end

---------------------------------------------------------------- input --

local function resultAction(action)
  if action == "again" then startRun() elseif action == "menu" then toMenu() end
end

function love.keypressed(key)
  if phase == "result" then
    if key == "space" or key == "return" or key == "r" then sounds.playUI(); startRun()
    elseif key == "escape" then sounds.playUI(); toMenu() end
    return
  end
  if menu_input.keypressed(key) then return end          -- a menu is open (or Esc just opened the pause menu)
  if phase == "play" then
    if key == "p" then menu_input.openPause()
    elseif key == "r" then startRun() end
  end
end

function love.mousepressed(x, y, button)
  if phase == "result" then
    if button ~= 1 then return end
    local w, h = love.graphics.getDimensions()
    local action = resultMenu.handleResultMenuClick(x, y, w, h, uiScale())
    if action then sounds.playUI() end
    resultAction(action)
    return
  end
  local w, h = love.graphics.getDimensions()
  menu_input.mousepressed(x, y, button, w, h, uiScale())
end

function love.gamepadpressed(_, button)
  if phase == "result" then
    if button == "dpup" or button == "dpdown" then resultSel = 3 - resultSel
    elseif button == "a" then sounds.playUI(); resultAction(resultSel == 1 and "again" or "menu")
    elseif button == "b" then sounds.playUI(); toMenu() end
    return
  end
  if not menu_input.gamepadpressed(button) and phase == "play" and button == "x" then startRun() end
end

---------------------------------------------------------------- drawing --

-- The level is drawn in the space the Ultimate UI HUD leaves free: the title band on top and the
-- stats column on the left (both laid out by ultimate_ui/ui/hud_screen.lua, in 1080p units).
local HUD_TOP, HUD_LEFT, MARGIN = 120, 310, 24

local function drawGame(w, h, scale)
  local x, y = math.floor(HUD_LEFT * scale), math.floor(HUD_TOP * scale)
  local m = math.floor(MARGIN * scale)
  Game.draw(world, x, y, w - x - m, h - y - m)
  ui.drawHUD({
    { "GEMS",  ("%d / %d"):format(world.gemsTotal - Game.gemsLeft(world), world.gemsTotal) },
    { "SCORE", world.score },
    { "LIVES", ("%d / %d"):format(world.lives, Game.LIVES) },
    { "TIME",  ("%.1f"):format(world.time) },
  }, w, h, scale)
end

function love.draw()
  local w, h = love.graphics.getDimensions()
  local scale = uiScale()
  local s = ui_state.getState()
  local mx, my = love.mouse.getPosition()

  crt.beginFrame()
  love.graphics.setColor(0.04, 0.045, 0.06, 1)
  love.graphics.rectangle("fill", 0, 0, w, h)

  if phase == "play" and world then drawGame(w, h, scale) end
  ui.drawVersionText(w, h, scale)
  ui.drawFPS(scale)

  -- the template's screens, top-most first (the same order menu_input.lua uses)
  if s.showTextureFilterMenu then ui.drawTextureFilterMenu(w, h, s.textureFilterSelection, mx, my, scale)
  elseif s.showOtherSettingsMenu then ui.drawOtherSettingsMenu(w, h, s.otherSettingsSelection, mx, my, scale)
  elseif s.showControllerMenu then ui.drawControllerMenu(w, h, s.controllerSelection, mx, my, scale)
  elseif s.showKeyboardMenu then ui.drawKeyboardMenu(w, h, s.keyboardSelection, mx, my, scale)
  elseif s.showSettings then ui.drawSettingsMenu(w, h, s.settingsSelection, mx, my, scale)
  elseif s.gamePaused then ui.drawPauseMenu(w, h, s.pauseSelection, mx, my, scale)
  elseif s.showMainMenu then ui.drawMainMenu(w, h, s.menuSelection, mx, my, scale)
  elseif phase == "result" then resultMenu.drawResultMenu(w, h, resultSel, mx, my, scale)
  end

  love.graphics.setColor(1, 1, 1, 1)
  crt.endFrame()
end
