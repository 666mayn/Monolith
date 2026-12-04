local ROOT = (...):match("^(.*)%.[^.]+$")
local ui = {}

local helpers             = require(ROOT .. ".ui.helpers")
local hud                 = require(ROOT .. ".ui.hud")
local main_menu           = require(ROOT .. ".ui.main_menu")
local pause_menu          = require(ROOT .. ".ui.pause_menu")
local loading_screen      = require(ROOT .. ".ui.loading_screen")
local settings_menu       = require(ROOT .. ".ui.settings_menu")
local keyboard_menu       = require(ROOT .. ".ui.keyboard_menu")
local controller_menu     = require(ROOT .. ".ui.controller_menu")
local other_settings_menu = require(ROOT .. ".ui.other_settings_menu")
local texture_filter_menu = require(ROOT .. ".ui.texture_filter_menu")

ui.resetPopupAnimation = helpers.resetPopupAnimation

ui.getFont = helpers.getFont

ui.drawVersionText = hud.drawVersionText
ui.drawFPS         = hud.drawFPS
ui.drawSidePanel   = hud.drawSidePanel
ui.drawGameTitle   = hud.drawGameTitle
ui.drawHUD         = hud.drawHUD       -- title + stats, editable in the sandbox (ui/hud_screen.lua)

ui.drawMainMenu        = main_menu.drawMainMenu
ui.handleMainMenuClick = main_menu.handleMainMenuClick
ui.getMainMenuRowCount = main_menu.getRowCount
ui.getMainMenuActionAt = main_menu.getActionAt

ui.drawPauseMenu        = pause_menu.drawPauseMenu
ui.handlePauseMenuClick = pause_menu.handlePauseMenuClick
ui.getPauseRowCount     = pause_menu.getRowCount
ui.getPauseActionAt     = pause_menu.getActionAt

ui.drawLoadingScreen = loading_screen.drawLoadingScreen

ui.drawSettingsMenu        = settings_menu.drawSettingsMenu
ui.handleSettingsMenuClick = settings_menu.handleSettingsMenuClick
ui.getSettingsRowCount     = settings_menu.getRowCount
ui.getSettingsActionAt     = settings_menu.getActionAt

ui.drawKeyboardMenu        = keyboard_menu.drawKeyboardMenu
ui.handleKeyboardMenuClick = keyboard_menu.handleKeyboardMenuClick
ui.getKeyboardRowCount     = keyboard_menu.getRowCount
ui.getKeyboardRowAt        = keyboard_menu.getRowAt

ui.drawControllerMenu        = controller_menu.drawControllerMenu
ui.handleControllerMenuClick = controller_menu.handleControllerMenuClick
ui.getControllerRowCount     = controller_menu.getRowCount
ui.getControllerRowAt        = controller_menu.getRowAt

ui.drawOtherSettingsMenu        = other_settings_menu.drawOtherSettingsMenu
ui.handleOtherSettingsMenuClick = other_settings_menu.handleOtherSettingsMenuClick
ui.getOtherSettingsRowCount     = other_settings_menu.getRowCount
ui.getOtherSettingsRowAt        = other_settings_menu.getRowAt

ui.drawTextureFilterMenu        = texture_filter_menu.drawTextureFilterMenu
ui.handleTextureFilterMenuClick = texture_filter_menu.handleTextureFilterMenuClick
ui.getTextureFilterRowCount     = texture_filter_menu.getRowCount
ui.getTextureFilterRowAt        = texture_filter_menu.getRowAt
ui.activateTextureFilterRow     = texture_filter_menu.activateRow

return ui
