local config = {
    title    = "P L A C E H O L D E R   G A M E",  -- spaced caps match the menu style; plain text works too
    subtitle = "",                                  -- optional line under the main-menu title ("" = none)
    version  = "v0.1.0",

    font = nil,                -- e.g. "boldpixels"

    fontRoles = {
    },
    fontNudge = {},

    textColor = { 0.96, 0.93, 0.82 },

    buttonRadius = 12,

    introVideos = {},          -- e.g. { "intros/intro1.ogv", "intros/intro2.ogv" }

    menuBackground = nil,      -- e.g. { image = "ultimate_ui/background/my_image.png", blur = 8, dim = 0.3 }

    startupChecks = true,

    screenShakeIntensity = 1.0, -- multiply your shake magnitude by this (0 disables it)
    showFPS = false,            -- hud.drawFPS() only draws when this is true
    fullscreen = true,          -- mirrored by the FULLSCREEN row; conf.lua should start fullscreen (t.window.fullscreen = true)
}

return config
