-- conf.lua  (Monolith base + ultimate_ui's minimum window)
function love.conf(t)
    t.identity = "love2d-monolith"   -- save folder (maps are saved in ./maps when run from source)
    t.version  = "11.5"
    t.console  = true                -- Windows: shows print() output (the shell logs tool faults there)

    t.window.title     = "Monolith"
    t.window.width     = 1280
    t.window.height    = 720
    t.window.minwidth  = 640
    t.window.minheight = 360
    t.window.resizable = true
    t.window.vsync     = 1

    -- Monolith always opens fullscreen (borderless, at the desktop resolution).
    -- F11 / Alt+Enter toggles it; `love . --windowed` starts windowed instead.
    t.window.fullscreen     = true
    t.window.fullscreentype = "desktop"

end
