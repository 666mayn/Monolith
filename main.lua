function love.load()
    love.graphics.setBackgroundColor(0.08, 0.08, 0.1)
end

function love.update(dt)
end

function love.draw()
    love.graphics.print("LOVE2d-Monolith", 20, 20)
end

function love.keypressed(key)
    if key == "escape" then love.event.quit() end
end