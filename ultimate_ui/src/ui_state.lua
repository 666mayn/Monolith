local ui_state = {}

local DEFAULTS = {
    gamePaused = false,
    showMainMenu = true,
    showSettings = false,
    settingsSelection = 1,
    showKeyboardMenu = false,
    keyboardSelection = 1,
    showControllerMenu = false,
    controllerSelection = 1,
    showOtherSettingsMenu = false,
    otherSettingsSelection = 1,
    showTextureFilterMenu = false,
    textureFilterSelection = 1,
    menuSelection = 1,
    pauseSelection = 1,
    pulseTime = 0,
}

local state = {}
for k, v in pairs(DEFAULTS) do state[k] = v end

function ui_state.getState() return state end

function ui_state.init()
    for k, v in pairs(DEFAULTS) do state[k] = v end
end

function ui_state.update(dt)
    state.pulseTime = state.pulseTime + dt
end

function ui_state.enterPlayScreen()
    state.showMainMenu = false
    state.gamePaused = false
    state.showSettings = false
    state.showKeyboardMenu = false
    state.showControllerMenu = false
    state.showOtherSettingsMenu = false
    state.showTextureFilterMenu = false
end

function ui_state.exitToMainMenu()
    state.showMainMenu = true
    state.gamePaused = false
    state.showSettings = false
    state.showKeyboardMenu = false
    state.showControllerMenu = false
    state.showOtherSettingsMenu = false
    state.showTextureFilterMenu = false
end

return ui_state
