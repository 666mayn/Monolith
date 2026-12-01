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
    -- Fullscreen is toggled in the MONOLITH settings menu (Ctrl+,); `love . --windowed` starts windowed instead.
    t.window.fullscreen     = true
    t.window.fullscreentype = "desktop"

    -- Pop-out tool windows (libs/multidisplay): a tool window is this same program started with --md-child=<tool>.
    -- Keep this LAST: for such a window it turns fullscreen / console off and places it on its monitor.
    -- In the main window it does nothing. If the library cannot load, Monolith simply starts without pop-out windows.
    pcall(function() require("libs.multidisplay").conf(t) end)
end
