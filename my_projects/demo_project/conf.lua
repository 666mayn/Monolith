-- conf.lua : window settings for the Gem Run demo (LOVE reads this before main.lua).
function love.conf(t)
    t.identity = "monolith-demo-gem-run"   -- the folder LOVE saves to (this demo saves nothing)
    t.version  = "11.5"

    t.window.title     = "Gem Run (Monolith demo)"
    t.window.width     = 960
    t.window.height    = 600
    t.window.minwidth  = 640
    t.window.minheight = 400
    t.window.resizable = true
    t.window.vsync     = 1
end
