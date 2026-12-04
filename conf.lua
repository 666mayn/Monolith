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

    t.window.fullscreen     = true
    t.window.fullscreentype = "desktop"

    pcall(function() require("libs.multidisplay").conf(t) end)
end
