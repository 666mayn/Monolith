return {
    restoreOnLaunch = true,

    skipIntro = true,

    autoReload = true,
    watchInterval = 0.5,                           -- seconds between disk checks
    watchIgnore = { ".git", "fonts", "exports" },   -- folders never scanned (exports/ is written by the editor)

    presets = {
        { 1280, 720 },   -- 16:9 default
        { 1920, 1080 },  -- uiScale 1.0, the layout reference
        { 1024, 768 },   -- 4:3
        { 800, 600 },    -- small 4:3
        { 1680, 720 },   -- ultrawide-ish
        { 640, 360 },    -- the minimum conf.lua allows
    },

    defaultBackground = {
        image = nil,
        blur  = 8,
        dim   = 0.30,
    },

    keys = {
        panel   = { "f1", "`" },
        resize  = { "f2" },
        pad     = { "f3" },
        log     = { "f4" },
        restart = { "f5" },
        reload  = { "f6" },
        loading = { "f7" },
        wipe    = { "f8" },
        saveDir = { "f9" },
        hide    = { "f10" },
        edit    = { "f11" },
        shot    = { "f12" },
    },

    jump = {
        ["1"] = "main",
        ["2"] = "pause",
        ["3"] = "settings",
        ["4"] = "keyboard",
        ["5"] = "controller",
        ["6"] = "other",
        ["7"] = "texture",
        ["8"] = "game",
    },

    padMap = {
        up = "dpup", down = "dpdown", left = "dpleft", right = "dpright",
        z = "a", x = "b", c = "x", v = "y",
        q = "leftshoulder", e = "rightshoulder",
        ["return"] = "start", tab = "back",
    },

    saveFiles = {
        "ultimate_ui_keybinds.txt",
        "ultimate_ui_controller.txt",
        "ultimate_ui_other_settings.txt",
        "ultimate_ui_texture_filter_choice.txt",
        "ultimate_ui_crt_filter_choice.txt",
        "ultimate_ui_sandbox_edits.txt",   -- everything done in the F11 editor (text, colors, fonts, ROUND, MOVE, background, dim, all-fonts)
    },
}
