-- suite/tools/ui.lua
-- The UI tool: the FULL Ultimate_UI editor. It runs the template's complete demo (menus, loading screen,
-- HUD, game canvas, texture filter + CRT) with the template's own input code, fullscreen, and has the
-- template's whole sandbox attached, exactly like the old standalone `love . --sandbox`:
--
--   F1 (or `)  help / state panel, then 1..8 jump to a screen     F2  window size    F3  fake gamepad
--   F4  event log     F5  restart the preview   F6  auto-reload    F7  loading screen preview
--   F8  reset saved settings + edits (press twice)   F9  open save folder   F10  hide overlay   F12  screenshot
--   F11 EDIT MODE: click any text / button, edit text, color, font, shape, roundness, position ...
--       Ctrl+E export this page      Ctrl+Shift+E export all pages     (see ultimate_ui/sandbox/README.md)
--       EXPORT = DUAL WRITE: with a project open every export goes straight into <project>/ultimate_ui/... (zero copy:
--       the Code explorer shows it at once) AND a backup copy goes to <Monolith>/ultimate_ui/exports/.
--       With no project open only the backup copy is written (suite/project.lua has the rules).
--
-- Monolith keys still work: Alt+1..3 switch tool, Ctrl+, Monolith settings (fullscreen lives there).
-- EXIT / Esc on the main menu returns to the previous tool (it does not quit Monolith).
-- The sandbox only ever wraps this tool's own callbacks (see sandbox.attach{ host = ... }), never LÖVE's.

local glue = require("suite.glue")
local paths = require("suite.paths")
local Project = require("suite.project")

local UI_TOOL = { id = "ui", title = "UI", fullscreen = false }

local shell
local UI, ui, ui_state, menu_input, input, config, textures, crt, loading_screen, sounds, other_settings
local failure            -- traceback string when the template could not start
local ready = false
local H                  -- the callbacks the sandbox wraps: load / update / draw / keypressed / ...
local sandboxOn = false
local projectLoaderActive = false
local projectLoaderInstalled = false
local lastProjSnap, lastMonoSnap = {}, {}
local watchTimer = 0

local uiScale = 1
local function updateUIScale()
  local _, h = love.graphics.getDimensions()
  uiScale = math.max(0.5, math.min(2, h / 1080))
end

------------------------------------------------------------------- the demo game --
-- Same placeholder game as the template's main.lua: a checkerboard on a 1920x1080 canvas that the bound
-- keys scroll. It exists so the HUD, the Keyboard/Controller pages and the Textures page have something to act on.
local game = {}
local GAME_W, GAME_H = 1920, 1080
local CELL = 120
local BLACK, GREY = 0.04, 0.30

local function gameLoad()
  game.canvas = textures.newCanvas(GAME_W, GAME_H)
  game.x, game.y, game.score, game.jumps = 0, 0, 0, 0
end

local function drawGameCanvas(w, h)
  love.graphics.push("all")
  love.graphics.setCanvas(game.canvas)
  love.graphics.origin()
  love.graphics.clear(BLACK, BLACK, BLACK, 1)
  love.graphics.setColor(GREY, GREY, GREY, 1)
  local cx, cy = math.floor(game.x / CELL), math.floor(game.y / CELL)
  local offX, offY = -(game.x % CELL), -(game.y % CELL)
  for row = 0, math.ceil(GAME_H / CELL) do
    for col = 0, math.ceil(GAME_W / CELL) do
      if (col + cx + row + cy) % 2 == 0 then
        love.graphics.rectangle("fill", offX + col * CELL, offY + row * CELL, CELL, CELL)
      end
    end
  end
  love.graphics.pop()
  local scale = math.min(w / GAME_W, h / GAME_H)
  local x = math.floor((w - GAME_W * scale) / 2)
  local y = math.floor((h - GAME_H * scale) / 2)
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(game.canvas, x, y, 0, scale, scale)
end

local function gameUpdate(dt)
  local speed = input.isDown("placeholder_sprint") and 800 or 400
  if input.isDown("placeholder_forward")  then game.y = game.y - speed * dt end
  if input.isDown("placeholder_backward") then game.y = game.y + speed * dt end
  if input.isDown("placeholder_left")     then game.x = game.x - speed * dt end
  if input.isDown("placeholder_right")    then game.x = game.x + speed * dt end
  game.score = game.score + dt
end

local function gameDraw(w, h)
  drawGameCanvas(w, h)
  ui.drawHUD({
    { "CANVAS", GAME_W .. "x" .. GAME_H },
    { "TIME", string.format("%.1f", game.score) },
    { "JUMPS", game.jumps },
    { "FILTER", string.upper(textures.getActive().id) },
    { "CRT", string.upper(crt.getActive().name) },
  }, w, h, uiScale)
  love.graphics.setFont(ui.getFont(18 * uiScale, "body"))
  love.graphics.setColor(0.7, 0.7, 0.7, 1)
  love.graphics.printf("Move with your bound keys -- [Esc] to pause", 0, h - 50 * uiScale, w, "center")
end

------------------------------------------------------------- the callbacks (as main.lua) --
-- Built fresh by boot(). The sandbox wraps these (attach{ host = H }) before H.load runs.
local function buildHost()
  local h = {}

  function h.load()
    updateUIScale()
    gameLoad()
    loading_screen.configure({
      onStart = function() sounds.playLoading() end,
      onFinish = function(target)
        sounds.stopLoading()
        if target == "game" then ui_state.enterPlayScreen() end
      end,
    })
    menu_input.configure({
      onPlay = function() loading_screen.start("game", sounds.loadingDuration(1.0), "LOADING...") end,
      onResume = function() ui_state.getState().gamePaused = false end,
      onExitToMenu = function() ui_state.exitToMainMenu(); ui.resetPopupAnimation("mainMenu") end,
      onExit = function() shell.back() end,       -- EXIT leaves the tool, not the app
    })
    ui_state.exitToMainMenu()
    ui.resetPopupAnimation("mainMenu")
  end

  function h.update(dt)
    updateUIScale()
    ui_state.update(dt)
    crt.update(dt)
    if loading_screen.update(dt) then return end
    local s = ui_state.getState()
    local inGame = not s.showMainMenu and not s.gamePaused and not menu_input.getCurrentScreenName()
    if inGame and not menu_input.isCapturing() then gameUpdate(dt) end
  end

  function h.draw()
    local w, hh = love.graphics.getDimensions()
    crt.beginFrame()
    love.graphics.setColor(0.04, 0.045, 0.06, 1)
    love.graphics.rectangle("fill", 0, 0, w, hh)
    local ls = loading_screen.getState()
    if ls.isLoading then
      ui.drawLoadingScreen(w, hh, uiScale, ls.loadTimer, ls.loadTimerMax, ls.loadLabel)
    else
      local s = ui_state.getState()
      local mx, my = love.mouse.getPosition()
      if not s.showMainMenu then gameDraw(w, hh) end
      ui.drawVersionText(w, hh, uiScale)
      ui.drawFPS(uiScale)
      if s.showTextureFilterMenu then ui.drawTextureFilterMenu(w, hh, s.textureFilterSelection, mx, my, uiScale)
      elseif s.showOtherSettingsMenu then ui.drawOtherSettingsMenu(w, hh, s.otherSettingsSelection, mx, my, uiScale)
      elseif s.showControllerMenu then ui.drawControllerMenu(w, hh, s.controllerSelection, mx, my, uiScale)
      elseif s.showKeyboardMenu then ui.drawKeyboardMenu(w, hh, s.keyboardSelection, mx, my, uiScale)
      elseif s.showSettings then ui.drawSettingsMenu(w, hh, s.settingsSelection, mx, my, uiScale)
      elseif s.gamePaused then ui.drawPauseMenu(w, hh, s.pauseSelection, mx, my, uiScale)
      elseif s.showMainMenu then ui.drawMainMenu(w, hh, s.menuSelection, mx, my, uiScale)
      end
    end
    love.graphics.setColor(1, 1, 1, 1)
    crt.endFrame()
  end

  function h.keypressed(key)
    if loading_screen.getState().isLoading then return end
    if not menu_input.keypressed(key) then
      if input.pressedKey("placeholder_jump", key) then game.jumps = game.jumps + 1 end
    end
  end

  function h.mousepressed(x, y, button)
    if loading_screen.getState().isLoading then return end
    local w, hh = love.graphics.getDimensions()
    menu_input.mousepressed(x, y, button, w, hh, uiScale)
  end

  function h.gamepadpressed(_, button)
    if loading_screen.getState().isLoading then return end
    if not menu_input.gamepadpressed(button) then
      if input.pressedButton("placeholder_jump", button) then game.jumps = game.jumps + 1 end
    end
  end

  return h
end

-------------------------------------------------------------------------- boot / reload --

local function compileLua(src, chunkName)
  local fn, err = (loadstring or load)(src, "@" .. chunkName)
  if not fn then error(err, 0) end
  return fn
end

local function installProjectLoader()
  if projectLoaderInstalled then return end
  projectLoaderInstalled = true
  local loaders = package.loaders or package.searchers
  table.insert(loaders, 2, function(name)
    if not projectLoaderActive or not glue.hasProject() then return nil end
    if name ~= "ultimate_ui" and not name:match("^ultimate_ui%.") then return nil end
    if name == "ultimate_ui.sandbox" or name:match("^ultimate_ui%.sandbox%.") then return nil end
    local base = name:gsub("%.", "/")
    local candidates = { base .. ".lua", base .. "/init.lua" }
    local sub = name:match("^ultimate_ui%.([%w_]+)$")
    if sub then candidates[#candidates + 1] = "ultimate_ui/src/" .. sub .. ".lua" end
    for _, rel in ipairs(candidates) do
      local src = glue.fs and glue.fs.read and glue.fs.read(rel)
      if type(src) == "string" then
        return function() return compileLua(src, rel)() end
      end
    end
    return nil
  end)
end

local function scanProjectUi(dir, out)
  if not (glue.hasProject() and glue.listFolder and glue.fs and glue.fs.mtime) then return out end
  local dirs, files = glue.listFolder(dir)
  for _, name in ipairs(files) do
    if name:match("%.lua$") then
      local rel = dir .. "/" .. name
      out[rel] = glue.fs.mtime(rel) or ""
    end
  end
  for _, sub in ipairs(dirs) do
    if sub ~= "sandbox" and sub ~= "exports" and sub ~= ".git" and sub ~= "fonts" then
      scanProjectUi(dir .. "/" .. sub, out)
    end
  end
  return out
end

local function scanMonoUi(dir, out)
  if not (love and love.filesystem and love.filesystem.getDirectoryItems) then return out end
  for _, name in ipairs(love.filesystem.getDirectoryItems(dir)) do
    local rel = dir .. "/" .. name
    local info = love.filesystem.getInfo(rel)
    if info then
      if info.type == "directory" then
        if name ~= "sandbox" and name ~= "exports" and name ~= ".git" and name ~= "fonts" then
          scanMonoUi(rel, out)
        end
      elseif info.type == "file" and name:match("%.lua$") then
        out[rel] = tostring(info.modtime or 0) .. ":" .. tostring(info.size or 0)
      end
    end
  end
  return out
end

local function scanUiSnapshots()
  return scanProjectUi("ultimate_ui", {}), scanMonoUi("ultimate_ui", {})
end

local function writeBackupCopy(rel, bytes)
  if type(bytes) ~= "string" then return false end
  local exDir = glue.exportsDir and glue.exportsDir()
  if not exDir then return false end
  return glue.writeReal(exDir .. "/" .. rel, bytes)
end

local function syncChangedUiFiles()
  local curProj, curMono = scanUiSnapshots()
  local changed = {}
  for rel, stamp in pairs(curProj) do
    if lastProjSnap[rel] ~= stamp then changed[#changed + 1] = { rel = rel, fromProject = true } end
  end
  for rel, stamp in pairs(curMono) do
    if lastMonoSnap[rel] ~= stamp then changed[#changed + 1] = { rel = rel, fromProject = false } end
  end
  if #changed == 0 then return nil end

  lastProjSnap, lastMonoSnap = curProj, curMono
  local backedUp = false
  for _, item in ipairs(changed) do
    local bytes
    if item.fromProject then
      bytes = glue.fs and glue.fs.read and glue.fs.read(item.rel)
    else
      bytes = love and love.filesystem and love.filesystem.read and love.filesystem.read(item.rel)
    end
    if writeBackupCopy(item.rel, bytes) then backedUp = true end
  end
  if backedUp and shell then shell.callTool("code", "refreshExplorer") end
  return changed[1].rel:match("([^/]+)$") or changed[1].rel
end

-- (re)load the template from scratch, so edits made in an outside editor (or exported) show up
local function boot()
  ready, failure, sandboxOn, H = false, nil, false, nil
  UI_TOOL.fullscreen = false
  if not love.filesystem.getInfo("ultimate_ui/init.lua") then
    failure = "ultimate_ui/ not found. Copy the template folder next to main.lua."
    return
  end
  installProjectLoader()
  paths.install()
  projectLoaderActive = true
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
    ui, ui_state, menu_input, input, config = UI.ui, UI.state, UI.menu_input, UI.input, UI.config
    textures, crt, loading_screen, sounds, other_settings = UI.textures, UI.crt, UI.loading, UI.sounds, UI.other_settings
    H = buildHost()
    -- the whole dev sandbox + widget editor, wrapping H only (never love.*)
    if UI.hasSandbox() then
      UI.sandbox.attach{
        host = H,
        watchRoot = "ultimate_ui",
        alwaysSandbox = true,
        -- Options > Hints: the 3-page tutorial. GOT IT lasts for the session (and survives preview restarts).
        hintsOn = function() return glue.hintsOn() end,
        hintState = glue.hintState("ui"),
        onHintDismiss = function() glue.dismissHint("ui") end,
        -- Ctrl+E / Ctrl+Shift+E: dual write (see the header). The sandbox only knows these two hooks.
        exportDir = glue.EXPORTS,
        exportMirror = function(rel, text) return Project.writeUiExport(rel, text) end,
        onExported = function()
          if shell then shell.callTool("code", "refreshExplorer") end     -- Code may live in another window
        end,
        onRestart = function(reason)
          syncChangedUiFiles()
          if shell then shell.toast("UI preview restarted (" .. tostring(reason) .. ")", 2.5, "ok") end
          UI_TOOL.reload()
        end,
      }
      sandboxOn = true
    end
    H.load()
  end, debug.traceback)
  lastProjSnap, lastMonoSnap = scanUiSnapshots()
  watchTimer = 0
  if ok then ready, UI_TOOL.fullscreen = true, true else failure = tostring(err) end
end

function UI_TOOL.reload() boot() end

---------------------------------------------------------------------------------- tool contract --

function UI_TOOL.load(sh) shell = sh end

-- fullscreen toggled from the Monolith settings menu: keep the template's FULLSCREEN row truthful
function UI_TOOL.fullscreenChanged(on)
  if ready and other_settings and other_settings.syncFullscreen then other_settings.syncFullscreen(on) end
end

-- Pop-out windows: the editor's state (screen, panels, F11 edits) is kept in the session file of the save folder, which
-- every window shares. So a snapshot only has to make sure that file is current; restore() restarts the preview from it.
function UI_TOOL.snapshot()
  if ready and H and H.quit then pcall(H.quit) end       -- the sandbox saves its session here
  return { screen = (ready and menu_input and menu_input.getCurrentScreenName()) or false }
end

-- Never saves anything: this copy may be an old one that was waiting in the other window.
function UI_TOOL.restore()
  ready, H = false, nil          -- enter() boots again and reads the saved session
  UI_TOOL.fullscreen = false
end

function UI_TOOL.projectChanged()
  if ready then UI_TOOL.reload() end
end

function UI_TOOL.enter()
  if not ready or not sandboxOn then
    boot()
  else
    local changed = syncChangedUiFiles()
    if changed then
      if shell then shell.toast("UI preview reloaded (" .. changed .. " changed)", 2.5, "ok") end
      UI_TOOL.reload()
    end
  end
  if ready then UI_TOOL.fullscreen = true end
end

function UI_TOOL.leave()
  UI_TOOL.fullscreen = false
  if ready then
    pcall(function() require("ultimate_ui.src.keybinds").cancelCapture() end)
    if H and H.quit then pcall(H.quit) end        -- the sandbox saves its session (screen, panels) here
  end
end

function UI_TOOL.update(dt)
  if not ready then return end
  watchTimer = watchTimer + (dt or 0)
  if watchTimer >= 0.5 then
    watchTimer = 0
    local changed = syncChangedUiFiles()
    if changed then
      if shell then shell.toast("UI preview reloaded (" .. changed .. " changed)", 2.5, "ok") end
      UI_TOOL.reload()
      return
    end
  end
  H.update(dt)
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
  H.draw()
  love.graphics.setColor(1, 1, 1, 1)
end

function UI_TOOL.status()
  if not ready then return failure and "ultimate_ui failed to start" or "ultimate_ui not started" end
  local where = glue.hasProject() and ("exports > " .. glue.projectName() .. " + backup") or "exports > backup only (no project)"
  return "UI editor: " .. (menu_input.getCurrentScreenName() or "game") .. "   |   " .. where
end

function UI_TOOL.keypressed(key, sc, isrepeat)
  if not ready then
    if key == "f5" and not isrepeat then boot() end
    return
  end
  H.keypressed(key, sc, isrepeat)
end

function UI_TOOL.keyreleased(key, sc)
  if ready and H.keyreleased then H.keyreleased(key, sc) end
end

function UI_TOOL.textinput(t)
  if ready and H.textinput then H.textinput(t) end
end

function UI_TOOL.mousepressed(x, y, button)
  if ready then H.mousepressed(x, y, button) end
end

function UI_TOOL.gamepadpressed(joystick, button)
  if ready then H.gamepadpressed(joystick, button) end
end

return UI_TOOL
