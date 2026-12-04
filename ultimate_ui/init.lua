local ROOT = ...
assert(type(ROOT) == "string",
    "ultimate_ui: load this folder with require(), e.g. require(\"ultimate_ui\")")

local DIR = (ROOT:gsub("%.", "/"))   -- filesystem path of this folder, from the game root

local UI = {
    root = ROOT,   -- module prefix, e.g. "ultimate_ui"
    dir  = DIR,    -- folder path,   e.g. "ultimate_ui"
}

local MODULES = {
    ui             = "ui",                       -- draw*/handle*Click/get* functions
    widgets        = "ui.widgets",               -- build your own data-driven screens
    state          = "src.ui_state",
    config         = "config",
    audio          = "src.audio",
    sounds         = "src.ui_sounds",                -- menu click + loading-screen sounds (sounds/ folder)
    fonts          = "src.fonts",
    keybinds       = "src.keybinds",
    controller     = "src.controller",
    input          = "src.input",
    menu_input     = "src.menu_input",
    other_settings = "src.other_settings",
    textures       = "src.texture_filter_manager",
    crt            = "src.crt_manager",
    loading        = "src.loading_screen",
    intro          = "src.intro_sequence",
    log            = "src.debuglog",
    checks         = "src.checks",                   -- startup self-check (run by UI.init)
    sandbox        = "sandbox",                  -- dev tool; see UI.hasSandbox()
}
for _, mod in pairs({
    "ui_state", "texture_filter_manager", "crt_manager", "loading_screen",
    "intro_sequence", "debuglog", "ui_sounds",
}) do
    MODULES[mod] = "src." .. mod
end

setmetatable(UI, {
    __index = function(t, key)
        local mod = MODULES[key]
        if not mod then return nil end
        local value = require(ROOT .. "." .. mod)
        rawset(t, key, value)
        return value
    end,
})

function UI.path(sub)
    return sub and (DIR .. "/" .. sub) or DIR
end

function UI.configure(overrides)
    local config = UI.config
    for k, v in pairs(overrides or {}) do config[k] = v end
    return UI
end

function UI.init()
    UI.textures.init()
    UI.crt.init()
    UI.fonts.load()
    UI.keybinds.init()
    UI.controller.init()
    UI.other_settings.init()
    UI.state.init()
    UI.loading.init()
    UI.sounds.refresh()  -- finds ui.* / loading.* (or the examples) in sounds/
    UI.checks.run()      -- warns (console + sandbox log) about missing image / fonts / filters ...
    return UI
end

function UI.hasSandbox()
    return love.filesystem.getInfo(DIR .. "/sandbox/init.lua") ~= nil
end

return UI
